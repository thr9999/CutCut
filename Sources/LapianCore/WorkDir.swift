import Foundation

/// 工作目录：一部片子一个文件夹，里面放着影片和「工程.json」。
/// 联网同步时，这个文件夹也是这部片子自己的 git 仓库：影片不上传，「工程.json」上传到它自己的远程仓库。
/// 本地使用时，它就只是一个文件夹：不碰 git，不联网。
public enum WorkDir {
    /// 能直接放的影片格式。
    public static let playable: Set<String> = ["mp4", "mov", "m4v"]
    /// 也是影片，但这个软件放不了，要先转格式。
    public static let unplayable: Set<String> = ["mkv", "avi", "rmvb", "rm", "wmv", "flv", "webm", "mpg", "mpeg", "3gp"]

    /// 只上传工程文件；影片和文件夹里别的东西都不上传。
    public static let ignoreRules = """
    # CutCut 的工作目录：只上传工程文件，影片和别的东西都留在本机
    /*
    !/\(ProjectLibrary.fileName)
    !/.gitignore
    !/.gitattributes

    """

    /// 看一眼一个文件夹：里面有什么，是不是已经建立好的工作目录。
    public struct Look: Equatable, Sendable {
        public var folder: URL
        public var exists = false
        public var writable = false
        public var videos: [URL] = []          // 能放的影片
        public var others: [URL] = []          // 是影片，但格式放不了
        public var hasProject = false          // 里面有「工程.json」
        public var isRepo = false              // 这个文件夹自己是一个 git 仓库
        public var outerRepo: String?          // 它在别的 git 仓库里面：那个仓库在哪
        public var remote: String?             // 连着的远程仓库

        /// 已经建立好：有工程、是仓库、连着远程。
        public var ready: Bool { hasProject && isRepo && remote != nil }

        public init(folder: URL) {
            self.folder = folder
        }
    }

    /// gitInstalled 为 false 时完全不碰 git（没装的时候一碰就会弹系统的安装提示）。
    public static func look(at folder: URL, gitInstalled: Bool = true) -> Look {
        var look = Look(folder: folder)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { return look }
        look.exists = true
        look.writable = fm.isWritableFile(atPath: folder.path)
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles])) ?? []
        let sorted = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for file in sorted {
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: file.path, isDirectory: &dir), !dir.boolValue else { continue }
            let ext = file.pathExtension.lowercased()
            if playable.contains(ext) {
                look.videos.append(file)
            } else if unplayable.contains(ext) {
                look.others.append(file)
            }
        }
        look.hasProject = fm.fileExists(atPath: folder.appendingPathComponent(ProjectLibrary.fileName).path)
        look.isRepo = fm.fileExists(atPath: folder.appendingPathComponent(".git").path)
        guard gitInstalled else { return look }
        if look.isRepo {
            let result = Git(cwd: folder).run(["remote", "get-url", "origin"], timeout: 10)
            if result.ok, !result.trimmed.isEmpty { look.remote = result.trimmed }
        } else {
            let top = Git(cwd: folder).run(["rev-parse", "--show-toplevel"], timeout: 10)
            if top.ok, !top.trimmed.isEmpty { look.outerRepo = top.trimmed }
        }
        return look
    }

    /// 建立工作目录之前要过的三关：影片、git、远程仓库。哪一关有问题，一句话说清楚。
    /// 本地使用时只有影片这一关。
    public enum Problem: Equatable, Sendable {
        case noFolder
        case notWritable
        case insideRepo(String)
        case noVideo
        case wrongFormat([String])
        case manyVideos([String])
        case noGit
        case noRemote
        case badRemote

        public enum Area: Sendable { case video, git, remote }

        public var area: Area {
            switch self {
            case .noFolder, .notWritable, .insideRepo, .noVideo, .wrongFormat, .manyVideos: return .video
            case .noGit: return .git
            case .noRemote, .badRemote: return .remote
            }
        }

        public var text: String {
            switch self {
            case .noFolder:
                return L("这不是一个文件夹。", "This is not a folder.")
            case .notWritable:
                return L("这个文件夹只能读、不能写，没法在里面建立项目。", "This folder is read-only, so a project can't be set up in it.")
            case .insideRepo(let path):
                return L("这个文件夹在另一个 git 仓库里面（\(path)）。一部片子要有自己的仓库，请换一个不在它里面的文件夹。",
                         "This folder is inside another git repository (\(path)). A film needs a repository of its own — choose a folder outside it.")
            case .noVideo:
                return L("文件夹里没有影片。放一个影片文件进来（mp4 或 mov），项目是照着它建立的。",
                         "There is no video in the folder. Put one video file in it (mp4 or mov) — the project is built from it.")
            case .wrongFormat(let names):
                return L("文件夹里的影片是 CutCut 放不了的格式：\(names.joined(separator: "、"))。请先转成 mp4 或 mov。",
                         "The video in the folder is in a format CutCut can't play: \(names.joined(separator: ", ")). Convert it to mp4 or mov first.")
            case .manyVideos(let names):
                return L("文件夹里有 \(names.count) 个影片：\(names.joined(separator: "、"))。一个工作目录只放一部片子，请只留一个。",
                         "There are \(names.count) videos in the folder: \(names.joined(separator: ", ")). A work folder holds one film — keep only one.")
            case .noGit:
                return L("这台电脑没有 git 环境。打开「终端」，输入 xcode-select --install 回车，按提示装好后再回来。",
                         "This Mac has no git. Open Terminal, type xcode-select --install, press Return, follow the prompts, then come back.")
            case .noRemote:
                return L("还没有指定远程仓库。在 github.com 新建一个空仓库，把它的地址贴到上面。",
                         "No remote repository yet. Create an empty repository on github.com and paste its address above.")
            case .badRemote:
                return L("看不懂这个地址。请粘贴仓库网页的地址，比如 https://github.com/用户名/仓库名",
                         "That address doesn't look right. Paste the repository's web address, e.g. https://github.com/user/repo")
            }
        }
    }

    public static func problems(_ look: Look, gitInstalled: Bool, remote: String, mode: UseMode = .online) -> [Problem] {
        var list: [Problem] = []
        if !look.exists {
            list.append(.noFolder)
        } else if !look.writable {
            list.append(.notWritable)
        } else if mode == .online, let outer = look.outerRepo {
            list.append(.insideRepo(outer))
        } else if look.videos.count > 1 {
            list.append(.manyVideos(look.videos.map(\.lastPathComponent)))
        } else if look.videos.isEmpty {
            list.append(look.others.isEmpty ? .noVideo : .wrongFormat(look.others.map(\.lastPathComponent)))
        }
        if mode == .local { return list }
        if !gitInstalled { list.append(.noGit) }
        let address = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.isEmpty {
            list.append(.noRemote)
        } else if RemoteAddress.candidates(for: address).isEmpty {
            list.append(.badRemote)
        }
        return list
    }

    /// 这个工程是不是照着这个影片做的。绑定过片源的看指纹；没绑定过的（旧软件导入的）看时长。
    public static func sameFilm(_ project: Project, _ video: VideoRef) -> Bool {
        if let bound = project.video.fingerprint { return bound == video.fingerprint }
        if let a = project.video.duration, let b = video.duration { return abs(a - b) <= 1 }
        return true
    }
}

/// 打开工作目录时看到的：和远程仓库比，谁多出来几次提交。
public enum RemoteCheck: Equatable, Sendable {
    case offline(String)                    // 连不上，没法知道
    case counts(ahead: Int, behind: Int)    // 本机多出来的、远程多出来的
}

/// 建立工作目录的结果。
public struct SetupReport: Sendable {
    public enum Source: Sendable {
        case fresh      // 照着影片新建的，已经传到远程
        case local      // 文件夹里原来就有工程，已经传到远程
        case remote     // 远程已经有这部片子的工程，拿下来了
        case merged     // 两边都有，合并了
    }
    public var project: Project
    public var source: Source
}

public enum SetupError: Error, LocalizedError, Equatable {
    case offline(String)
    case upload(String)
    case otherFilmRemote(title: String, video: String)
    case otherFilmLocal(title: String, video: String)

    public var errorDescription: String? {
        switch self {
        case .offline(let why):
            return L("连不上远程仓库：地址不对、这台电脑没有权限，或者现在没有网络。\n（\(why)）",
                     "Can't reach the remote repository: wrong address, no permission for this Mac, or no network right now.\n(\(why))")
        case .upload(let why):
            let readOnly = why.contains("read only") || why.contains("read-only") || why.contains("denied")
            return readOnly
                ? L("连上了远程仓库，但这台电脑只有读的权限，传不上去。\n（\(why)）",
                    "Connected to the remote repository, but this Mac can only read it — nothing can be uploaded.\n(\(why))")
                : L("连上了远程仓库，但第一次同步没有成功。\n（\(why)）",
                    "Connected to the remote repository, but the first sync failed.\n(\(why))")
        case .otherFilmRemote(let title, let video):
            return L("这个远程仓库里已经有《\(title)》的工程，它是照着另一个影片（\(video)）做的，和文件夹里的影片对不上。一部片子一个仓库：请换一个空仓库，或者把文件夹里的影片换成对的那个。",
                     "This remote repository already holds the project “\(title)”, made from a different video (\(video)) than the one in the folder. One film, one repository: use an empty repository, or put the right video in the folder.")
        case .otherFilmLocal(let title, let video):
            return L("文件夹里已有的「\(ProjectLibrary.fileName)」是《\(title)》的，它是照着另一个影片（\(video)）做的，和文件夹里的影片对不上。",
                     "The “\(ProjectLibrary.fileName)” already in the folder belongs to “\(title)”, made from a different video (\(video)) than the one in the folder.")
        }
    }
}

extension SyncEngine {
    /// 取一次远程，看两边差几次提交。打开工作目录时先看这个：远程有新提交就要先同步。
    public func checkRemote() -> RemoteCheck {
        guard isRepo, remoteURL != nil else {
            return .offline(L("这个文件夹还没有连上远程仓库", "This folder isn't connected to a remote repository"))
        }
        let fetch = git(["fetch", "--prune", "origin"], network: true)
        guard fetch.ok else { return .offline(fetch.message) }
        let ref = "refs/remotes/origin/\(branch)"
        let hasRemote = git(["rev-parse", "-q", "--verify", ref]).ok
        let hasLocal = git(["rev-parse", "-q", "--verify", "HEAD^{commit}"]).ok
        func count(_ rev: String) -> Int { Int(git(["rev-list", "--count", rev]).trimmed) ?? 0 }
        if !hasRemote { return .counts(ahead: hasLocal ? count("HEAD") : 0, behind: 0) }
        if !hasLocal { return .counts(ahead: 0, behind: count(ref)) }
        let both = git(["rev-list", "--left-right", "--count", "HEAD...\(ref)"])
        let parts = both.trimmed.split(whereSeparator: { $0 == "\t" || $0 == " " }).compactMap { Int($0) }
        guard both.ok, parts.count == 2 else { return .counts(ahead: 0, behind: 0) }
        return .counts(ahead: parts[0], behind: parts[1])
    }

    /// 远程仓库（上一次取回来的样子）里的一个文件。
    public func remoteFile(_ name: String) -> Data? {
        let result = git(["show", "refs/remotes/origin/\(branch):\(name)"])
        return result.ok ? result.stdout : nil
    }

    /// 建立工作目录：在这个文件夹里建仓库、连上远程，然后看两边各有什么。
    /// - 远程是空的：把这里的工程（文件夹里原有的，或者照着影片新建的 fresh）传上去。
    /// - 远程已经有这部片子的工程：拿下来；这里也有的话两边合并。
    /// - 远程的工程是照着别的影片做的：不建立。
    /// 任何一步没成，文件夹恢复成原来的样子。
    public func setUp(remote url: String, fresh: Project, video: VideoRef) throws -> SetupReport {
        let fm = FileManager.default
        let name = root.lastPathComponent
        let file = root.appendingPathComponent(ProjectLibrary.fileName)
        let extras = [".gitignore", ".gitattributes"]
        let wasRepo = isRepo
        let oldRemote = remoteURL
        let hadExtras = extras.filter { fm.fileExists(atPath: root.appendingPathComponent($0).path) }
        let original = try? Data(contentsOf: file)

        func undo() {
            if wasRepo {
                try? setRemote(oldRemote)
            } else {
                try? fm.removeItem(at: root.appendingPathComponent(".git"))
                for extra in extras where !hadExtras.contains(extra) {
                    try? fm.removeItem(at: root.appendingPathComponent(extra))
                }
            }
            if let original {
                try? original.write(to: file, options: .atomic)
            } else {
                try? fm.removeItem(at: file)
            }
        }

        do {
            var mine: Project?
            if let original {
                let found = try ProjectLibrary.decode(original, name: name)
                guard WorkDir.sameFilm(found, video) else {
                    throw SetupError.otherFilmLocal(title: found.title, video: found.video.name)
                }
                mine = found
            }
            try ensureRepo()
            try setRemote(url)
            let fetch = git(["fetch", "--prune", "origin"], network: true)
            guard fetch.ok else { throw SetupError.offline(fetch.message) }
            let ref = "refs/remotes/origin/\(branch)"
            var theirs: Project?
            if git(["rev-parse", "-q", "--verify", ref]).ok, let data = remoteFile(ProjectLibrary.fileName) {
                let found = try ProjectLibrary.decode(data, name: name)
                guard WorkDir.sameFilm(found, video) else {
                    throw SetupError.otherFilmRemote(title: found.title, video: found.video.name)
                }
                theirs = found
            }

            let source: SetupReport.Source
            let empty = !git(["rev-parse", "-q", "--verify", "HEAD^{commit}"]).ok
            if theirs != nil, mine == nil, empty {
                // 这台电脑上还什么都没有：直接用远程的
                let reset = git(["reset", "--hard", ref])
                guard reset.ok else { throw SyncError.git(reset.message) }
                source = .remote
            } else {
                if mine == nil { try ProjectLibrary.encode(fresh).write(to: file, options: .atomic) }
                let result = sync(message: "建立工作目录（\(deviceName)）")
                switch result.state {
                case .synced: break
                case .offline(let why): throw SetupError.offline(why)
                case .failed(let why): throw SetupError.upload(why)
                case .localOnly: throw SetupError.offline(L("没有连上远程仓库", "Not connected to a remote repository"))
                }
                source = theirs != nil ? .merged : (mine != nil ? .local : .fresh)
            }
            let project = try ProjectLibrary.decode(Data(contentsOf: file), name: name)
            return SetupReport(project: project, source: source)
        } catch {
            undo()
            throw error
        }
    }
}
