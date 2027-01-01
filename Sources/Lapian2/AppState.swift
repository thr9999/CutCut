import AVFoundation
import AppKit
import LapianCore
import Observation

/// 三个界面，每个只干一件事。
enum Workspace: Int, CaseIterable, Identifiable {
    case split = 0     // 拆分：在全片上打切点
    case annotate      // 标记：一次只看一个片段
    case scenes        // 分场：把连续的镜头归成一场

    var id: Int { rawValue }
    var title: String { (Lang.english ? ["Split", "Annotate", "Scenes"] : ["拆分", "标记", "分场"])[rawValue] }
}

struct Banner: Equatable {
    var text: String
    var id = UUID()
}

struct AlertInfo: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var primary = L("好", "OK")
    var action: (() -> Void)?
    var secondary: String?
    var secondaryAction: (() -> Void)?
}

/// 抬起来还没落下的刀（C 按着的时候）。
struct RaisedKnife: Equatable {
    var chosen: Facing?      // 按住 C 时用 ← → 选的朝向；没选就用默认的
    var shown = false        // 举稳了（按住超过一小会儿，或者选了朝向）：片子停下，亮出前后帧
    var anchor: Double?      // 播放中按下 C 时画面上的那一帧。轻点一下就切在它上面，片子不用停
}

enum SheetKind: String, Identifiable {
    case library, sync, shortcuts, setup, mode
    var id: String { rawValue }
}

/// 「建立项目」面板上的东西：这个文件夹现在什么样，这台电脑有没有 git，填的远程仓库，上一次没建成的原因。
/// 本地使用时只看影片，git 和远程仓库那两样都没有。
struct SetupInfo: Equatable {
    var look: WorkDir.Look
    var gitInstalled: Bool
    var address = ""         // 填的远程仓库地址
    var mode = UseMode.online
    var working = false      // 正在连接、建立
    var problem: String?     // 点了「建立」没建成：为什么
    var videoProblem = false // 没建成是因为影片（打不开）；否则问题出在远程仓库那一关
    var key: String?         // GitHub 还不认识这台电脑：要加到账号里的钥匙
    var keyPage: URL?
}

/// 点了「建立」之后的结果。
enum SetupOutcome {
    case done
    case needsKey(publicKey: String, page: URL?, reason: String)   // GitHub 还不认识这台电脑
    case badVideo(String)                                          // 文件夹里的影片打不开
    case failed(String)
}

@MainActor @Observable
final class AppState {
    @ObservationIgnored let store = LocalStore()
    /// 读写「工程.json」用它。它的 root 是以前的片库（应用旁边的「拉片工程」），只用来把旧工程带进新的工作目录。
    @ObservationIgnored private(set) var library: ProjectLibrary
    @ObservationIgnored let player = PlayerController()
    @ObservationIgnored let thumbs = ThumbnailStore()
    /// 画面里真正有内容的那一块（0–1）。片子自带黑边时，前后帧只画这一块。
    private(set) var frameCrop = ThumbnailStore.fullFrame
    @ObservationIgnored private var cropTask: Task<Void, Never>?
    @ObservationIgnored private(set) var sync: SyncModel!

    /// 这台电脑怎么用：联网同步，还是本地使用（不碰 git、不联网）。第一次打开时选一次；还没选过是 nil。
    private(set) var mode: UseMode?
    @ObservationIgnored private var afterMode: URL?     // 选完使用方式以后接着要打开的东西

    // 片库
    var entries: [ProjectEntry] = []       // 打开过的工作目录，最近的在前
    var unreadable: [String] = []
    var setup: SetupInfo?                  // 正要建立项目的那个文件夹

    // 当前工程
    private(set) var project: Project?
    private(set) var folder: URL?
    private(set) var videoURL: URL?
    private(set) var layout = Layout()
    var workspace: Workspace = .split {
        didSet { if oldValue != workspace { workspaceChanged() } }
    }
    var currentID: String? {           // 当前片段：拆分里跟着播放头走，标记里是正在看的那一个
        didSet { if oldValue != currentID { armed = nil } }
    }
    /// 标记里哪一栏的箭头亮着：下一个点的词接在后面，记的是镜头里的过渡（全景→近景）。
    private(set) var armed: Aspect?
    var selection: Set<String> = []    // 分场里选中的片段
    var selectedSceneID: String?       // 分场里当前的一场
    private(set) var zoomSeconds: Double = 0   // 拆分的进度条看多长的一段；0 是全片
    private(set) var barHold: Double?  // 鼠标按在进度条上时，它显示的那一段先不动：这是那一段的起点
    var stripWidth: CGFloat = FrameStrip.defaultWidth      // 看前后帧时一帧画多宽
    var focusDescription = 0           // 加一就把光标放进「描述」
    var focusSceneTitle = 0            // 加一就把光标放进「场名」
    private(set) var selectionCursor: String?   // 分场里键盘走到的那张卡片
    var reverseScrub = false {         // 触控板滑动方向反过来
        didSet { if oldValue != reverseScrub { store.update { $0.reverseScrub = reverseScrub } } }
    }
    /// 界面用英文。换的只是界面上的写法，工程里存的东西不变。
    var english = false {
        didSet {
            guard oldValue != english else { return }
            Lang.english = english
            store.update { $0.english = english }
        }
    }

    // 刀和前后帧
    private(set) var knife: RaisedKnife?   // 按着 C：刀抬起来了，还没落
    private(set) var peeking = false       // 按着 V：看前后帧
    var hoverKnife: Knife?                 // 前后帧里鼠标停在哪把刀上（那把刀上会冒出一个去掉它的按钮）
    var barPointer: CGFloat?               // 放大的进度条上鼠标在哪（离左边多远）；不在上面就是没有
    @ObservationIgnored private var knifeTimer: Task<Void, Never>?
    @ObservationIgnored private var barGlide: Task<Void, Never>?

    // 提示
    var banner: Banner?
    var alert: AlertInfo?
    var sheet: SheetKind?
    var busy: String?

    @ObservationIgnored private var undoStack: [(segments: [Segment], marks: [Mark])] = []
    @ObservationIgnored private var redoStack: [(segments: [Segment], marks: [Mark])] = []
    @ObservationIgnored private var lastEditKey: String?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private(set) var dirty = false
    @ObservationIgnored private var hashTask: Task<Void, Never>?
    @ObservationIgnored private var selectionAnchor: String?
    @ObservationIgnored private var saveErrorShown = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var pendingOpen: URL?
    var focusMarkID: String?           // 刚加的镜头内标记，光标放进去

    /// 拆分的进度条看多长的一段，两档：全片、三分钟。
    static let zoomLevels: [Double] = [0, 180]

    init() {
        let path = AppPaths.env["LAPIAN_LIBRARY"] == nil ? store.state.libraryPath : nil
        library = ProjectLibrary(root: path.map { URL(fileURLWithPath: $0) } ?? AppPaths.defaultLibrary())
        // 以前的档位更多（有过十分钟档）：只要是放大的，都归到三分钟
        let zoom = store.state.zoomSeconds ?? 0
        zoomSeconds = AppState.zoomLevels.contains(zoom) ? zoom : (zoom <= 0 ? 0 : 180)
        let wide = CGFloat(store.state.stripWidth ?? Double(FrameStrip.defaultWidth))
        stripWidth = FrameStrip.widths.contains(wide) ? wide : FrameStrip.defaultWidth
        reverseScrub = store.state.reverseScrub ?? false
        english = store.state.english ?? true      // 没选过语言的，默认是英文；点过「中」的会记住
        Lang.english = english
        // 以前就在用的（已经有工作目录）一直是联网同步，不用再问；全新的第一次打开时问
        mode = UseMode(rawValue: store.state.useMode ?? "") ?? (store.state.workDirs.isEmpty ? nil : .online)
        sync = SyncModel(app: self)
        player.onTime = { [weak self] t in self?.timeChanged(t) }
    }

    var deviceName: String { store.state.deviceName ?? AppPaths.defaultDeviceName }
    var duration: Double { player.hasVideo ? player.duration : (project?.video.duration ?? 0) }
    var hasVideo: Bool { player.hasVideo }
    var currentInfo: SegmentInfo? { layout.info(for: currentID) }

    /// 底下要不要换成那一排前后帧。
    var stripShown: Bool { peeking || knife?.shown == true }

    /// 标记和分场里出现的片段：不包括还没闭合的部分。
    var workable: [SegmentInfo] { layout.segments.filter { $0.seg.kind != .uncut } }

    // MARK: - 启动

    func start() async {
        reloadEntries()
        started = true
        let pending = pendingOpen
        pendingOpen = nil
        guard mode != nil else {
            // 第一次用：先选怎么用
            afterMode = pending
            sheet = .mode
            return
        }
        // 要打开的是工作文件：先把上次的工作目录开起来，它多半就是给那部片子的
        if pending == nil || pending.map(WorkFile.isWorkFile) == true,
           let last = store.state.lastWorkDir, FileManager.default.fileExists(atPath: last) {
            // 接着开上次的工作目录。它要是不完整了，就停在欢迎页，什么都不弹
            await openFolder(URL(fileURLWithPath: last), quiet: true)
            if let raw = store.state.lastWorkspace, let saved = Workspace(rawValue: raw), project != nil {
                workspace = saved
            }
        }
        if let pending { await openAny(pending) }
    }

    /// 选了使用方式：第一次打开时，或者后来在菜单里改。
    func chooseMode(_ chosen: UseMode) async {
        let old = mode
        mode = chosen
        store.update { $0.useMode = chosen.rawValue }
        sheet = nil
        if let url = afterMode {
            afterMode = nil
            await openAny(url)
        } else if let old, old != chosen, let folder {
            // 开着的这部片子按新的方式重新打开：改成联网而它还没有仓库的话，会亮出「建立项目」
            leaveProject()
            await sync.detach()
            await openFolder(folder)
        }
    }

    /// 打开过的工作目录。文件夹不在了（挪走了、硬盘没插）的先不显示，记录留着。
    func reloadEntries() {
        var list: [ProjectEntry] = []
        var bad: [String] = []
        var seen = Set<String>()
        let fm = FileManager.default
        for path in store.state.workDirs {
            let folder = URL(fileURLWithPath: path)
            guard fm.fileExists(atPath: library.fileURL(in: folder).path) else { continue }
            if let project = try? library.load(folder: folder) {
                if seen.insert(project.id).inserted { list.append(ProjectEntry(folder: folder, project: project)) }
            } else {
                bad.append(folder.lastPathComponent)
            }
        }
        entries = list
        unreadable = bad
    }

    private func remember(_ folder: URL) {
        let path = folder.path
        store.update { state in
            state.workDirs.removeAll { $0 == path }
            state.workDirs.insert(path, at: 0)
            state.lastWorkDir = path
        }
        reloadEntries()
    }

    /// 从「最近的工作目录」里去掉一个。只是不再列出来，文件夹和远程仓库都不动。
    func forgetEntry(_ entry: ProjectEntry) {
        if project?.id == entry.id { closeProject() }
        let path = entry.folder.path
        store.update { state in
            state.workDirs.removeAll { $0 == path }
            if state.lastWorkDir == path { state.lastWorkDir = nil }
        }
        reloadEntries()
    }

    // MARK: - 提示

    func show(_ text: String) {
        let item = Banner(text: text)
        banner = item
        Task {
            try? await Task.sleep(for: .seconds(text.count > 30 ? 7 : 3))
            if banner == item { banner = nil }
        }
    }

    // MARK: - 打开

    private func facts(for url: URL) async throws -> (Fingerprint.Sampled, Double) {
        let sampled = try await Task.detached(priority: .userInitiated) {
            try Fingerprint.sampled(of: url)
        }.value
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard duration.isFinite, duration > 0, !tracks.isEmpty else { throw PlayerError.noVideo }
        return (sampled, duration)
    }

    private enum Match {
        case same
        case bindable
        case mismatch
    }

    /// 严格模式：指纹对不上就不是这个工程的片源。
    /// 还没绑定过片源的工程（从旧软件导入的），时长对得上才允许绑定。
    private func match(_ project: Project, _ sampled: Fingerprint.Sampled, _ duration: Double) -> Match {
        if let bound = project.video.fingerprint {
            return bound == sampled.fingerprint ? .same : .mismatch
        }
        if let recorded = project.video.duration, abs(recorded - duration) > 1 { return .mismatch }
        return .bindable
    }

    private func describe(name: String, size: Int64?, duration: Double?) -> String {
        var parts = [name]
        if let size { parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        if let duration { parts.append(Timecode.clock(duration)) }
        return parts.joined(separator: L("，", ", "))
    }

    private func mismatchAlert(_ project: Project, url: URL, _ sampled: Fingerprint.Sampled, _ duration: Double) {
        let bound = describe(name: project.video.name, size: project.video.size, duration: project.video.duration)
        let given = describe(name: url.lastPathComponent, size: sampled.size, duration: duration)
        let message = L("""
        工程绑定的片源：\(bound)
        这个影片：\(given)

        片源对不上，切点和标记多半会错位，所以不能用它打开这个工程。原来的影片确实找不回来时，用菜单「文件 → 更换片源…」。
        """, """
        The project's video: \(bound)
        This video: \(given)

        They don't match, so the cuts and notes would most likely be off — this video can't open the project. If the original really is gone, use File → Replace Video….
        """)
        alert = AlertInfo(title: L("这不是《\(project.title)》用的那个影片", "This is not the video “\(project.title)” was made with"),
                          message: message)
    }

    /// 拖进来、选文件夹、从访达打开，都走这里。给的是影片文件时，它所在的文件夹就是工作目录。
    func openAny(_ url: URL) async {
        guard started else {
            pendingOpen = url
            return
        }
        guard mode != nil else {
            afterMode = url
            sheet = .mode
            return
        }
        if WorkFile.isWorkFile(url) {
            await importWork(from: url)
            return
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            await openFolder(url)
        } else if project != nil, !player.hasVideo {
            // 正开着的工程还没找到影片：把这个文件给它
            await attachVideo(url)
        } else {
            await openFolder(url.deletingLastPathComponent())
        }
    }

    private func inspect(_ folder: URL) async -> (WorkDir.Look, Bool) {
        // 本地使用：完全不碰 git，连装没装都不看
        let local = mode == .local
        return await Task.detached(priority: .userInitiated) {
            if local { return (WorkDir.look(at: folder, gitInstalled: false), false) }
            let git = Git.isInstalled()
            return (WorkDir.look(at: folder, gitInstalled: git), git)
        }.value
    }

    /// 打开一个文件夹。已经建立好的工作目录直接打开；还没建立的，亮出「建立项目」，缺什么写在上面。
    /// quiet：启动时接着开上次的文件夹，它要是不完整了，什么都不弹。
    func openFolder(_ url: URL, quiet: Bool = false) async {
        guard mode != nil else {
            // 还没选怎么用：先选，选完接着开这个文件夹
            if !quiet {
                afterMode = url
                sheet = .mode
            }
            return
        }
        let folder = url.standardizedFileURL
        busy = L("正在看这个文件夹…", "Looking at the folder…")
        let (look, git) = await inspect(folder)
        busy = nil
        let local = mode == .local
        if local, look.hasProject {
            await openLocalDir(folder)
        } else if !local, look.ready, git {
            await openWorkDir(look)
        } else if !quiet {
            setup = SetupInfo(look: look, gitInstalled: git, address: look.remote ?? "", mode: local ? .local : .online)
            sheet = .setup
        }
    }

    /// 「建立项目」面板开着的时候重新看一眼文件夹（比如刚把影片放进去）。
    func refreshSetup() async {
        guard let folder = setup?.look.folder else { return }
        let (look, git) = await inspect(folder)
        if setup?.look.folder == folder {
            setup?.look = look
            setup?.gitInstalled = git
        }
    }

    /// 点了「建立」。没建成的原因留在面板上。
    func runSetup() async {
        guard let info = setup, !info.working else { return }
        setup?.working = true
        setup?.problem = nil
        setup?.videoProblem = false
        let outcome = await setUpWorkDir(address: info.address)
        setup?.working = false
        switch outcome {
        case .done:
            break
        case .needsKey(let publicKey, let page, let reason):
            if setup?.key != nil {
                // 已经给过钥匙了还是连不上
                setup?.problem = L("还是连不上。检查一下：钥匙有没有加到账号里、仓库地址对不对、这个账号能不能往这个仓库里写。",
                                   "Still can't connect. Check: was the key added to the account, is the address right, can this account write to the repository?")
                    + (reason.isEmpty ? "" : L("\n（\(reason)）", "\n(\(reason))"))
            }
            setup?.key = publicKey
            setup?.keyPage = page
        case .badVideo(let message):
            setup?.problem = message
            setup?.videoProblem = true
        case .failed(let message):
            setup?.problem = message.isEmpty ? nil : message
        }
    }

    /// 英文里「几次提交」的说法。
    private func commits(_ n: Int) -> String { n == 1 ? "1 new commit" : "\(n) new commits" }

    /// 打开一个建立好的工作目录。先看远程仓库有没有新的提交：有，就先同步下来再打开。
    private func openWorkDir(_ look: WorkDir.Look, skipCheck: Bool = false, arrival: String? = nil) async {
        let folder = look.folder
        leaveProject()
        await sync.detach()
        await sync.attach(folder)
        var note = arrival
        var unreachable: String?
        if !skipCheck {
            busy = L("正在看远程仓库有没有新的提交…", "Checking the remote repository for new commits…")
            switch await sync.check() {
            case .offline(let why):
                unreachable = why
            case .counts(let ahead, let behind) where behind > 0:
                busy = L("远程仓库有 \(behind) 次新提交，正在同步…", "The remote repository has \(commits(behind)). Syncing…")
                let result = await sync.syncNow()
                guard case .synced = result?.state else {
                    busy = nil
                    let why = sync.detail
                    await sync.detach()
                    alert = AlertInfo(
                        title: L("远程仓库有 \(behind) 次新提交，但没能同步下来", "The remote repository has \(commits(behind)), but syncing them down failed"),
                        message: why + L("\n\n要先把它们同步下来，才好接着做。解决以后重新打开这个文件夹。",
                                         "\n\nThey should be synced down before you carry on. Once that is sorted out, open the folder again."),
                        secondary: L("先打开这台电脑上的", "Open What's on This Mac"),
                        secondaryAction: { [weak self] in
                            Task { await self?.openWorkDir(look, skipCheck: true) }
                        })
                    return
                }
                note = ahead > 0
                    ? L("远程仓库有 \(behind) 次新提交，已经同步下来；这台电脑的 \(ahead) 次也传上去了",
                        "\(commits(behind)) on the remote repository synced down; \(ahead) from this Mac went up")
                    : L("远程仓库有 \(behind) 次新提交，已经同步下来了", "\(commits(behind)) on the remote repository synced down")
            case .counts(let ahead, _):
                note = ahead > 0
                    ? L("远程仓库没有新的提交；这台电脑有 \(ahead) 次提交还没上传，现在补传",
                        "No new commits on the remote repository; \(ahead) from this Mac are being uploaded now")
                    : L("远程仓库没有新的提交", "No new commits on the remote repository")
            }
            busy = nil
        }
        let loaded: Project
        do {
            loaded = try library.load(folder: folder)
        } catch {
            await sync.detach()
            alert = AlertInfo(title: L("打不开这个工作目录", "Can't open this work folder"),
                              message: "\(folder.path)\n\n\(error.localizedDescription)")
            return
        }
        remember(folder)
        await loadEntry(ProjectEntry(folder: folder, project: loaded))
        guard project != nil else { return }
        if let unreachable {
            alert = AlertInfo(
                title: L("连不上远程仓库，不知道它有没有新的提交", "The remote repository can't be reached, so new commits can't be checked"),
                message: L("现在打开的是这台电脑上的内容。可以先做，连上以后会自动同步，两边的改动会合并。\n（\(unreachable)）",
                           "What is open now is what's on this Mac. You can carry on; once it is reachable again it syncs on its own and both sides are merged.\n(\(unreachable))"))
        } else if !player.hasVideo {
            show(missingVideo(loaded))
        } else if let note {
            show(note)
        }
        // 上次没来得及上传的、刚才记下的，这会儿补上
        Task { await sync.syncNow() }
    }

    private func missingVideo(_ project: Project) -> String {
        L("文件夹里没有《\(project.title)》的影片（\(project.video.name)）。把它放进这个文件夹再打开，或者直接拖进窗口",
          "The video of “\(project.title)” (\(project.video.name)) isn't in the folder. Put it there and open again, or drop it into the window")
    }

    /// 本地使用：打开一个有工程的文件夹。不碰 git，不联网；影片照样要核对。
    private func openLocalDir(_ folder: URL, arrival: String? = nil) async {
        leaveProject()
        await sync.detach()
        let loaded: Project
        do {
            loaded = try library.load(folder: folder)
        } catch {
            alert = AlertInfo(title: L("打不开这个工作目录", "Can't open this work folder"),
                              message: "\(folder.path)\n\n\(error.localizedDescription)")
            return
        }
        remember(folder)
        await loadEntry(ProjectEntry(folder: folder, project: loaded))
        guard project != nil else { return }
        if !player.hasVideo {
            show(missingVideo(loaded))
        } else if let arrival {
            show(arrival)
        }
    }

    /// 以前的片库（应用旁边的「拉片工程」）里有没有照着这个影片做的工程。有就带过来，原来的文件不动。
    private func carriedOver(for video: VideoRef, title: String) -> Project? {
        let old = library.list().entries.map(\.project)
        if let same = old.first(where: { $0.video.fingerprint != nil && $0.video.fingerprint == video.fingerprint }) {
            return same
        }
        return old.first {
            $0.video.fingerprint == nil && ($0.title == title || $0.video.name == video.name) && WorkDir.sameFilm($0, video)
        }
    }

    /// 「建立项目」：过了影片、git、远程仓库三关，就在这个文件夹里建仓库、连远程、第一次同步，然后打开。
    /// 本地使用时只有影片这一关：照着它建一个工程，存在这个文件夹里。
    func setUpWorkDir(address: String) async -> SetupOutcome {
        guard let folder = setup?.look.folder else { return .failed("") }
        let local = mode == .local
        let (look, git) = await inspect(folder)
        setup?.look = look
        setup?.gitInstalled = git
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let problems = WorkDir.problems(look, gitInstalled: git, remote: address, mode: local ? .local : .online)
        guard problems.isEmpty, let file = look.videos.first else {
            return .failed(problems.map(\.text).joined(separator: "\n"))
        }
        guard let (sampled, duration) = try? await facts(for: file) else {
            return .badVideo(L("「\(file.lastPathComponent)」打不开：文件坏了，或者里面的编码 CutCut 放不了。换一个 mp4 或 mov 试试。",
                             "“\(file.lastPathComponent)” can't be opened: the file is damaged, or its codec isn't one CutCut can play. Try another mp4 or mov."))
        }
        let video = VideoRef(name: file.lastPathComponent, size: sampled.size, duration: duration,
                             fingerprint: sampled.fingerprint)
        let title = file.deletingPathExtension().lastPathComponent
        var fresh = Project.new(title: title, video: video, deviceName: deviceName)
        var carried = false
        if !look.hasProject, let old = carriedOver(for: video, title: title) {
            fresh = old
            carried = true
        }
        if local {
            var arrival = carried
                ? L("项目建立好了：带上了原来片库里《\(fresh.title)》的内容", "Project set up: the work on “\(fresh.title)” from the old library came along")
                : L("项目建立好了", "Project set up")
            if look.hasProject {
                // 面板开着的时候文件夹里有了工程：沿用它，但它得是照着这个影片做的
                guard let found = try? library.load(folder: folder) else {
                    return .failed(LibraryError.unreadable(folder.lastPathComponent).localizedDescription)
                }
                guard WorkDir.sameFilm(found, video) else {
                    return .failed(SetupError.otherFilmLocal(title: found.title, video: found.video.name).localizedDescription)
                }
                arrival = L("项目建立好了：沿用了文件夹里原有的工程", "Project set up: the project already in the folder was kept")
            } else {
                do {
                    try library.save(fresh, in: folder)
                } catch {
                    return .failed(error.localizedDescription)
                }
            }
            sheet = nil
            setup = nil
            await openLocalDir(folder, arrival: arrival)
            return .done
        }
        let url: String
        switch await sync.probe(address) {
        case .ok(let found): url = found
        case .needsKey(let key, let page, let reason): return .needsKey(publicKey: key, page: page, reason: reason)
        case .failed(let message): return .failed(message)
        }
        switch await sync.setUp(folder: folder, url: url, fresh: fresh, video: video) {
        case .failure(let error):
            return .failed(error.localizedDescription)
        case .success(let report):
            let arrival: String
            switch report.source {
            case .fresh:
                arrival = carried
                    ? L("项目建立好了：带上了原来片库里《\(fresh.title)》的内容，已经传到远程仓库",
                        "Project set up: the work on “\(fresh.title)” from the old library came along and is uploaded to the remote repository")
                    : L("项目建立好了，已经传到远程仓库", "Project set up and uploaded to the remote repository")
            case .local:
                arrival = L("项目建立好了：沿用了文件夹里原有的工程，已经传到远程仓库",
                            "Project set up: the project already in the folder was kept and uploaded to the remote repository")
            case .remote:
                arrival = L("远程仓库里已经有这部片子的工程，拿下来了", "The remote repository already had this film's project — it was downloaded")
            case .merged:
                arrival = L("这里和远程仓库各有一份这部片子的工程，已经合成一份", "This folder and the remote repository each had a project for this film — they were merged")
            }
            sheet = nil
            setup = nil
            await openWorkDir(WorkDir.look(at: folder, gitInstalled: git), skipCheck: true, arrival: arrival)
            return .done
        }
    }

    /// 打开工作目录里的工程：影片就在这个文件夹里。不在的话再去别处找；都找不到就先只打开文字部分。
    private func loadEntry(_ entry: ProjectEntry) async {
        busy = L("正在找《\(entry.project.title)》的影片…", "Looking for the video of “\(entry.project.title)”…")
        defer { busy = nil }
        let fm = FileManager.default
        var candidates: [URL] = WorkDir.look(at: entry.folder, gitInstalled: false).videos
        if let path = store.state.videoPaths[entry.id] { candidates.append(URL(fileURLWithPath: path)) }
        for hint in store.state.legacyHints[entry.id] ?? [] { candidates.append(URL(fileURLWithPath: hint)) }
        var folders = store.state.searchFolders.map { URL(fileURLWithPath: $0) }
        if let sibling = AppPaths.siblingVideos() { folders.insert(sibling, at: 0) }
        for folder in folders { candidates.append(folder.appendingPathComponent(entry.project.video.name)) }
        if let size = entry.project.video.size {
            // 改过名字的同一个文件：同一批文件夹里大小一样的
            for folder in folders {
                let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey],
                                                         options: [.skipsHiddenFiles])) ?? []
                for file in files where (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ Int64($0 ?? -1) }) == size {
                    candidates.append(file)
                }
            }
        }
        var seen = Set<String>()
        for url in candidates where seen.insert(url.standardizedFileURL.path).inserted && fm.fileExists(atPath: url.path) {
            guard let (sampled, duration) = try? await facts(for: url) else { continue }
            switch match(entry.project, sampled, duration) {
            case .same:
                await open(entry, video: url, sampled, duration, bind: false)
                return
            case .bindable:
                await open(entry, video: url, sampled, duration, bind: true)
                return
            case .mismatch:
                continue
            }
        }
        openWithoutVideo(entry)
    }

    /// 给已经打开的工程指定片源（拖进来或者选文件）。
    func attachVideo(_ url: URL) async {
        guard let project, let folder else { return }
        busy = L("正在核对影片…", "Checking the video…")
        defer { busy = nil }
        guard let (sampled, duration) = try? await facts(for: url) else {
            alert = AlertInfo(title: L("打不开这个影片", "Can't open this video"), message: url.lastPathComponent)
            return
        }
        let entry = ProjectEntry(folder: folder, project: project)
        switch match(project, sampled, duration) {
        case .same: await open(entry, video: url, sampled, duration, bind: false)
        case .bindable: await open(entry, video: url, sampled, duration, bind: true)
        case .mismatch: mismatchAlert(project, url: url, sampled, duration)
        }
    }

    private func open(_ entry: ProjectEntry, video url: URL, _ sampled: Fingerprint.Sampled, _ duration: Double,
                      bind: Bool) async {
        leaveProject()
        var loaded = entry.project
        if bind {
            // 第一次打开旧工程：把这个文件记成它的片源
            loaded.video = VideoRef(name: url.lastPathComponent, size: sampled.size, duration: duration,
                                    fingerprint: sampled.fingerprint)
            loaded.touch(by: deviceName)
            _ = try? library.save(loaded, in: entry.folder)
            reloadEntries()
            sync.noteLocalChange()
        }
        do {
            try await player.load(url)
        } catch {
            alert = AlertInfo(title: L("打不开这个影片", "Can't open this video"), message: url.lastPathComponent)
            return
        }
        // 记下这部片子一帧多长：只框住一帧的片段（独立帧）要靠它认出来
        var frameNoted = false
        if abs((loaded.video.frame ?? 0) - player.frameDuration) > 1e-7 {
            let before = loaded.segments
            loaded.video.frame = player.frameDuration
            loaded.normalize()
            if loaded.segments != before { loaded.touch(by: deviceName) }
            frameNoted = true
        }
        project = loaded
        folder = entry.folder
        videoURL = url
        thumbs.setAsset(player.asset)
        findPictureArea()
        layout = loaded.layout(duration: player.duration)
        if frameNoted {
            dirty = true
            scheduleSave()
            sync.noteLocalChange()
        }
        store.update {
            $0.videoPaths[loaded.id] = url.path
            $0.lastProjectID = loaded.id
            let dir = url.deletingLastPathComponent().path
            if !$0.searchFolders.contains(dir) { $0.searchFolders.append(dir) }
        }
        let position = min(store.state.positions[loaded.id] ?? 0, max(0, player.duration - 1))
        player.seek(to: player.frameStart(position))
        currentID = loaded.segments[loaded.index(at: position)].id
        workspace = .split
        applyRange()
        startFullHash(loaded, url)
    }

    private func openWithoutVideo(_ entry: ProjectEntry) {
        leaveProject()
        project = entry.project
        folder = entry.folder
        videoURL = nil
        thumbs.setAsset(nil)
        layout = entry.project.layout(duration: entry.project.video.duration ?? 0)
        currentID = workable.first?.id ?? entry.project.segments.first?.id
        store.update { $0.lastProjectID = entry.id }
        workspace = .split
    }

    /// 离开当前工程前：存盘、记住看到哪了。
    private func leaveProject() {
        sheatheKnife()
        endPeek()
        saveNow()
        hashTask?.cancel()
        if let project, player.hasVideo {
            store.update { $0.positions[project.id] = player.time }
        }
        player.unload()
        thumbs.setAsset(nil)
        cropTask?.cancel()
        frameCrop = ThumbnailStore.fullFrame
        dropBarHold()
        project = nil
        folder = nil
        videoURL = nil
        layout = Layout()
        undoStack = []
        redoStack = []
        lastEditKey = nil
        selection = []
        selectedSceneID = nil
        currentID = nil
    }

    /// discard：不存盘就关（工程在别的电脑上已经删了）。
    func closeProject(discard: Bool = false) {
        if discard { dirty = false }
        leaveProject()
        store.update {
            $0.lastProjectID = nil
            $0.lastWorkDir = nil
        }
        reloadEntries()
        // 没上传的传上去，然后同步松手
        Task { await sync.detach() }
    }

    // MARK: - 全量校验（后台）

    private func fileKey(_ url: URL) -> String {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(size)|\(Int(modified))"
    }

    private func startFullHash(_ project: Project, _ url: URL) {
        hashTask?.cancel()
        let key = fileKey(url)
        if project.video.fullHash != nil, store.state.verifiedFull[project.id] == key { return }
        let id = project.id
        hashTask = Task.detached(priority: .utility) { [weak self] in
            guard let hash = (try? Fingerprint.full(of: url, shouldCancel: { Task.isCancelled })) ?? nil else { return }
            await self?.fullHashDone(projectID: id, url: url, key: key, hash: hash)
        }
    }

    private func fullHashDone(projectID: String, url: URL, key: String, hash: String) {
        guard var current = project, current.id == projectID, videoURL == url else { return }
        if let expected = current.video.fullHash {
            if expected == hash {
                store.update { $0.verifiedFull[projectID] = key }
            } else {
                let title = current.title
                closeProject()
                alert = AlertInfo(title: L("这不是《\(title)》用的那个影片", "This is not the video “\(title)” was made with"),
                                  message: L("抽样核对一致，但完整校验发现文件内容不一样，已经关闭。请换回原来的影片文件。",
                                             "The quick check matched, but the full check found different content, so the project was closed. Please put the original video file back."))
            }
        } else {
            current.video.fullHash = hash
            current.touch(by: deviceName)
            project = current
            dirty = true
            scheduleSave()
            sync.noteLocalChange()
            store.update { $0.verifiedFull[projectID] = key }
        }
    }

    // MARK: - 更换片源

    func replaceSource(with url: URL) async {
        guard let old = project, let folder else { return }
        busy = L("正在核对影片…", "Checking the video…")
        defer { busy = nil }
        guard let (sampled, duration) = try? await facts(for: url) else {
            alert = AlertInfo(title: L("打不开这个影片", "Can't open this video"), message: url.lastPathComponent)
            return
        }
        saveNow()
        // 先把现在的工程原样备份一份
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let backup = AppPaths.backups.appendingPathComponent("\(old.title) 更换片源前 \(formatter.string(from: Date())).json")
        do {
            try FileManager.default.createDirectory(at: AppPaths.backups, withIntermediateDirectories: true)
            try ProjectLibrary.encode(old).write(to: backup)
        } catch {
            alert = AlertInfo(title: L("没能备份现在的工程，所以没有更换片源", "The project couldn't be backed up, so the video was not replaced"),
                              message: error.localizedDescription)
            return
        }
        var changed = old
        changed.video = VideoRef(name: url.lastPathComponent, size: sampled.size, duration: duration,
                                 fingerprint: sampled.fingerprint)
        changed.touch(by: deviceName)
        _ = try? library.save(changed, in: folder)
        reloadEntries()
        await open(ProjectEntry(folder: folder, project: changed), video: url, sampled, duration, bind: false)
        sync.noteLocalChange()
        show(L("片源已更换。更换前的工程备份在：\(backup.path)", "Video replaced. The project as it was is backed up at: \(backup.path)"))
    }

    // MARK: - 改内容

    /// 所有修改都走这里：可撤销、自动存盘、自动同步。
    /// key 相同的连续修改（比如连着打字）算一步撤销。
    func edit(key: String? = nil, _ change: (inout Project) -> Void) {
        guard var changed = project else { return }
        let before = changed
        change(&changed)
        guard changed != before else { return }
        if key == nil || key != lastEditKey {
            undoStack.append((before.segments, before.marks))
            if undoStack.count > 300 { undoStack.removeFirst() }
        }
        lastEditKey = key
        redoStack = []
        changed.touch(by: deviceName)
        apply(changed)
    }

    private func apply(_ changed: Project) {
        project = changed
        layout = changed.layout(duration: duration)
        dirty = true
        scheduleSave()
        sync.noteLocalChange()
        repairSelection()
    }

    func undo() {
        guard var current = project, let previous = undoStack.popLast() else { return }
        redoStack.append((current.segments, current.marks))
        current.segments = previous.segments
        current.marks = previous.marks
        current.normalize()
        current.touch(by: deviceName)
        lastEditKey = nil
        apply(current)
    }

    func redo() {
        guard var current = project, let next = redoStack.popLast() else { return }
        undoStack.append((current.segments, current.marks))
        current.segments = next.segments
        current.marks = next.marks
        current.normalize()
        current.touch(by: deviceName)
        lastEditKey = nil
        apply(current)
    }

    /// 同步或合并之后，用新的内容换掉内存里的工程。
    func replaceProject(_ changed: Project, markDirty: Bool) {
        project = changed
        layout = changed.layout(duration: duration)
        undoStack = []
        redoStack = []
        lastEditKey = nil
        if markDirty {
            dirty = true
            scheduleSave()
        }
        repairSelection()
    }

    // MARK: - 存盘

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    /// 同步进行中不写盘（免得和 git 抢同一个文件），同步结束后会再存。
    func saveNow(force: Bool = false) {
        guard dirty, let project, let folder else { return }
        if sync.isRunning && !force { return }
        do {
            try library.save(project, in: folder)
            dirty = false
            if let i = entries.firstIndex(where: { $0.id == project.id }) { entries[i].project = project }
        } catch {
            if !saveErrorShown {
                saveErrorShown = true
                alert = AlertInfo(title: L("存盘失败", "Saving failed"), message: "\(folder.path)\n\n\(error.localizedDescription)")
            }
        }
    }

    // MARK: - 播放范围和当前片段

    private func timeChanged(_ t: Double) {
        // 进度条那一段要是还按着不动（没收到松开鼠标的那一下），播放头一走出去就放开它
        if let hold = barHold, barGlide == nil, t < hold - 0.5 || t > hold + barZoom + 0.5 { barHold = nil }
        guard workspace == .split, let project else { return }
        let id = project.segments[project.index(at: t)].id
        if id != currentID { currentID = id }
    }

    /// 根据所在界面，告诉播放器只放哪一段。
    func applyRange() {
        guard player.hasVideo else { return }
        switch workspace {
        case .split:
            player.setRange(start: 0, end: player.duration)
        case .annotate:
            if let info = currentInfo {
                player.setRange(start: info.start, end: info.end)
            }
        case .scenes:
            // 选中什么就放什么
            let picked = selection.compactMap { layout.info(for: $0) }
            if let a = picked.map(\.start).min(), let b = picked.map(\.end).max() {
                player.setRange(start: a, end: b)
            } else if let scene = layout.scene(startID: selectedSceneID) {
                player.setRange(start: scene.start, end: scene.end)
            }
        }
    }

    private func workspaceChanged() {
        sheatheKnife()
        endPeek()
        dropBarHold()
        store.update { $0.lastWorkspace = workspace.rawValue }
        guard project != nil else { return }
        player.pause()
        switch workspace {
        case .split:
            applyRange()
            timeChanged(player.time)
        case .annotate:
            let wanted = currentID ?? layout.segments.first?.id
            select(nearestWorkable(to: wanted), keepTime: true)
        case .scenes:
            let info = layout.info(for: nearestWorkable(to: currentID))
            selection = info.map { [$0.id] } ?? []
            selectionAnchor = info?.id
            selectionCursor = info?.id
            selectedSceneID = info.flatMap { layout.scene(of: $0)?.startID } ?? layout.scenes.first?.startID
            applyRange()
            clampTimeToRange()
        }
    }

    private func nearestWorkable(to id: String?) -> String? {
        let list = workable
        guard !list.isEmpty else { return nil }
        guard let id, let index = layout.info(for: id)?.index else { return list.first?.id }
        if let exact = list.first(where: { $0.id == id }) { return exact.id }
        return (list.last { $0.index < index } ?? list.first)?.id
    }

    private func clampTimeToRange() {
        guard player.hasVideo else { return }
        if player.time < player.rangeStart - 0.001 || player.time > player.rangeEnd - player.frameDuration * 0.5 {
            player.seek(to: player.rangeStart)
        }
    }

    /// 在标记里切到某个片段。
    func select(_ id: String?, keepTime: Bool = false) {
        guard let id, let info = layout.info(for: id) else { return }
        player.pause()
        currentID = id
        lastEditKey = nil
        applyRange()
        if keepTime, player.time >= info.start - 0.001, player.time < info.end - player.frameDuration * 0.5 { return }
        player.seek(to: info.start)
    }

    /// 修改之后，选中的东西可能不在了（被合并掉了）：重新对齐。
    private func repairSelection() {
        guard let project else { return }
        switch workspace {
        case .split:
            currentID = project.segments[project.index(at: player.time)].id
        case .annotate:
            if layout.info(for: currentID) == nil || currentInfo?.seg.kind == .uncut {
                currentID = nearestWorkable(to: project.segments[project.index(at: player.time)].id)
            }
            applyRange()
            clampTimeToRange()
        case .scenes:
            selection = selection.filter { layout.info(for: $0) != nil }
            if layout.scene(startID: selectedSceneID) == nil {
                let info = layout.info(for: selection.first) ?? workable.first
                selectedSceneID = info.flatMap { layout.scene(of: $0)?.startID }
            }
            applyRange()
        }
    }

    // MARK: - 走动

    func goPrevious() { move(-1) }
    func goNext() { move(1) }

    private func move(_ direction: Int) {
        switch workspace {
        case .split:
            // 上一个 / 下一个切点
            guard let info = currentInfo else { return }
            if direction < 0 {
                let atStart = player.time - info.start < player.frameDuration * 1.5
                let target = atStart && info.index > 0 ? layout.segments[info.index - 1].start : info.start
                player.seek(to: target)
            } else if info.index + 1 < layout.segments.count {
                player.seek(to: layout.segments[info.index + 1].start)
            }
        case .annotate:
            let list = workable
            guard let i = list.firstIndex(where: { $0.id == currentID }) else {
                select(list.first?.id)
                return
            }
            let j = i + direction
            if list.indices.contains(j) { select(list[j].id) }
        case .scenes:
            moveScene(direction)
        }
    }

    /// 分场里用 ← → 一张一张走；按着 Shift 是连着选。
    func moveCard(_ direction: Int, extend: Bool) {
        let list = workable
        guard !list.isEmpty else { return }
        guard let current = selectionCursor ?? selection.first,
              let i = list.firstIndex(where: { $0.id == current }) else {
            clickCard(list[0].id, extend: false)
            return
        }
        let j = i + direction
        if list.indices.contains(j) { clickCard(list[j].id, extend: extend) }
    }

    /// 分场里用 ↑ ↓ 一场一场走。
    func moveScene(_ direction: Int) {
        let scenes = layout.scenes.filter { scene in
            layout.segments[scene.range].contains { $0.seg.kind != .uncut }
        }
        guard !scenes.isEmpty else { return }
        let i = scenes.firstIndex { $0.startID == selectedSceneID } ?? (direction > 0 ? -1 : scenes.count)
        selectScene(scenes[min(max(i + direction, 0), scenes.count - 1)].startID)
    }

    // MARK: - 景别、角度、运镜、进入方式

    /// 这四栏只有镜头才有。
    private var shotInfo: SegmentInfo? {
        guard let info = currentInfo, info.seg.kind == .shot else { return nil }
        return info
    }

    /// 点了行尾的箭头：亮起来，下一个点的词接在后面；再点一下熄掉。
    func toggleArmed(_ aspect: Aspect) {
        guard aspect.flows, let info = shotInfo, !info.seg[keyPath: aspect.path].isEmpty else { return }
        armed = armed == aspect ? nil : aspect
    }

    func disarm() { armed = nil }

    /// 点了一个词。平时是换掉最后一段（点它自己是去掉）；箭头亮着，或者 then 为真（按着 ⇧ 点），是往后接一段。
    func pick(_ aspect: Aspect, _ option: String, then: Bool = false) {
        guard let info = shotInfo else { return }
        let adding = aspect.flows && (then || armed == aspect)
        armed = nil
        setChain(info, aspect, Chain.pick(info.seg[keyPath: aspect.path], option, then: adding))
    }

    /// 点了链上的某一段：去掉它。
    func removeStage(_ aspect: Aspect, at index: Int) {
        guard let info = shotInfo else { return }
        armed = nil
        setChain(info, aspect, Chain.remove(info.seg[keyPath: aspect.path], at: index))
    }

    /// 按键轮着换最后一段。箭头亮着的时候，这一下是往后接一段。
    func cycle(_ aspect: Aspect, backward: Bool) {
        guard let info = shotInfo else { return }
        if armed == aspect {
            extend(aspect)
            return
        }
        armed = nil
        setChain(info, aspect, Chain.cycle(info.seg[keyPath: aspect.path],
                                           options: aspect.options + [Chain.beyond], backward: backward))
    }

    /// 按键往后接一段（⌥Q ⌥W ⌥E），接上以后用轮换键去挑。
    func extend(_ aspect: Aspect) {
        guard aspect.flows, let info = shotInfo else { return }
        armed = nil
        setChain(info, aspect, Chain.extend(info.seg[keyPath: aspect.path], options: aspect.options))
    }

    /// 按键退掉最后一段（⌥⇧Q ⌥⇧W ⌥⇧E）。
    func retract(_ aspect: Aspect) {
        guard aspect.flows, let info = shotInfo else { return }
        armed = nil
        setChain(info, aspect, Chain.retract(info.seg[keyPath: aspect.path]))
    }

    private func setChain(_ info: SegmentInfo, _ aspect: Aspect, _ value: String) {
        // 同一段里换来换去算一步；每接上或退掉一段另算一步，撤销的时候一段一段退
        edit(key: "aspect|\(info.id)|\(aspect.rawValue)|\(Chain.stages(value).count)") {
            guard let i = $0.index(of: info.id) else { return }
            $0.segments[i][keyPath: aspect.path] = value
        }
    }

    func cycleKind(backward: Bool) {
        guard let info = currentInfo else { return }
        let all = SegmentKind.selectable(for: info.seg.state, single: info.single)
        guard !all.isEmpty else { return }
        let i = all.firstIndex(of: info.seg.kind) ?? 0
        setKind(info.id, all[(i + (backward ? all.count - 1 : 1)) % all.count])
    }

    /// 前后走一步：平时走一帧，按着 ⌘ 走一秒。看前后帧的时候（按着 V，或者刀举着）也一样。
    func nudge(_ direction: Int, bySecond: Bool) {
        guard player.hasVideo else { return }
        if !bySecond {
            player.step(direction)
        } else {
            player.pause()
            // 走整一秒，落在最近的一帧上
            let target = player.nearestFrameStart(player.time + Double(direction))
            let lower = player.rangeStart
            let upper = max(lower, player.rangeEnd - player.frameDuration)
            player.seek(to: min(max(target, lower), player.frameStart(upper)))
        }
    }

    // MARK: - 进度条伸缩

    /// 现在真的在用的是哪一档：片子比这一档还短，就等于全片。
    var barZoom: Double { zoomAvailable(zoomSeconds) ? zoomSeconds : 0 }

    /// 这一档对这部片子有没有意义。
    func zoomAvailable(_ level: Double) -> Bool { level == 0 || level < duration }

    static func zoomName(_ level: Double) -> String {
        level == 0 ? L("全片", "All") : L("\(Int((level / 60).rounded())) 分钟", "\(Int((level / 60).rounded())) min")
    }

    /// 直接换到某一档。
    func setZoom(_ level: Double, announce: Bool = false) {
        guard AppState.zoomLevels.contains(level), zoomAvailable(level) else { return }
        guard level != barZoom || level != zoomSeconds else { return }
        dropBarHold()
        zoomSeconds = level
        store.update { $0.zoomSeconds = level }
        if announce {
            show(level == 0 ? L("进度条：全片", "Timeline: whole film")
                            : L("进度条：看 \(AppState.zoomName(level))", "Timeline: \(AppState.zoomName(level))"))
        }
    }

    /// 进度条放大（+1）或缩小（-1）一档。
    func changeZoom(_ direction: Int) {
        let levels = AppState.zoomLevels.filter { zoomAvailable($0) }
        let i = levels.firstIndex(of: barZoom) ?? 0
        let j = min(max(i + direction, 0), levels.count - 1)
        setZoom(levels[j], announce: true)
    }

    /// 拆分界面的进度条现在显示片子的哪一段。放大以后，这一段总是以播放头为中心（到了片头片尾就贴着边）。
    var barWindow: ClosedRange<Double> {
        let total = max(duration, 0.001)
        let span = barZoom
        guard span > 0 else { return 0...total }
        let start = min(max(barHold ?? centeredBarStart, 0), total - span)
        return start...(start + span)
    }

    private var centeredBarStart: Double {
        min(max(player.time - barZoom / 2, 0), max(0, duration - barZoom))
    }

    /// 鼠标在放大了的进度条上按下：它显示的那一段先别跟着播放头挪，不然越拖跑得越快。
    func holdBar() {
        guard barZoom > 0 else { return }
        barGlide?.cancel()
        barGlide = nil
        if barHold == nil { barHold = barWindow.lowerBound }
    }

    /// 鼠标松开：那一段滑回去，播放头回到中间。
    func releaseBar() {
        guard let from = barHold, barGlide == nil else { return }
        let begun = ProcessInfo.processInfo.systemUptime
        barGlide = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let progress = (ProcessInfo.processInfo.systemUptime - begun) / 0.22
                if progress >= 1 {
                    self.barHold = nil
                    self.barGlide = nil
                    return
                }
                let eased = 1 - pow(1 - progress, 3)
                self.barHold = from + (self.centeredBarStart - from) * eased
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func dropBarHold() {
        barGlide?.cancel()
        barGlide = nil
        barHold = nil
    }

    // MARK: - 刀

    /// 举着的这把刀朝哪边：按住 C 时自己选的，或者默认的（和前面最近的一刀相反）。
    var knifeFacing: Facing {
        if let chosen = knife?.chosen { return chosen }
        guard let project else { return .left }
        let frame = knife?.anchor ?? player.frameStart(player.time)
        return project.defaultFacing(atFrame: frame, tolerance: player.frameDuration * 0.5)
    }

    /// 按下 C：抬刀。轻点一下马上落；按住不放，片子停下来，可以用 ← → 选朝向。
    func raiseKnife() {
        guard player.hasVideo, project != nil, workspace != .scenes else { return }
        knifeTimer?.cancel()
        knife = RaisedKnife(anchor: player.isPlaying ? player.shownFrameStart() : nil)
        knifeTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(240))
            if !Task.isCancelled { self?.steadyKnife() }
        }
    }

    /// 刀举稳了：片子停在按下 C 时的那一帧，亮出前后帧。
    private func steadyKnife() {
        guard var raised = knife, !raised.shown else { return }
        player.pause()
        if let anchor = raised.anchor { player.seek(to: anchor) }
        raised.anchor = nil
        raised.shown = true
        knife = raised
    }

    /// 按住 C 时按 ← →：这一刀朝左还是朝右。
    func turnKnife(_ facing: Facing) {
        guard knife != nil else { return }
        steadyKnife()
        knife?.chosen = facing
    }

    /// 松开 C：落刀。
    func dropKnife() {
        guard let raised = knife else { return }
        knifeTimer?.cancel()
        knife = nil
        cutHere(facing: raised.chosen, frame: raised.anchor)
    }

    /// 收刀，不切（按住 C 时按 Esc，或者窗口切走了）。
    func sheatheKnife() {
        knifeTimer?.cancel()
        if knife != nil { knife = nil }
    }

    /// 在一帧上落一刀。facing 不给就用默认的朝向；frame 不给就是现在画面上这一帧。
    /// 朝右的刀落在这一帧前面，朝左的刀落在这一帧后面。
    func cutHere(facing chosen: Facing? = nil, frame: Double? = nil) {
        guard player.hasVideo, project != nil, workspace != .scenes else { return }
        let start = frame ?? player.shownFrameStart()
        let next = player.frameStart(after: start)
        let tolerance = player.frameDuration * 0.5
        let total = duration
        var facing = Facing.left
        var result: CutResult = .fixed
        edit {
            facing = chosen ?? $0.defaultFacing(atFrame: start, tolerance: tolerance)
            result = $0.cut(at: facing == .right ? start : next, facing: facing, duration: total, minGap: tolerance)
        }
        guard let project else { return }
        switch result {
        case .added:
            // 这一帧现在所在的片段
            let info = layout.segments[project.index(at: start + tolerance)]
            let closed = info.seg.state == .closed
            if info.single {
                show(L("\(facing.glyph) 这一帧被单独框起来了：它是独立帧，不算镜头",
                       "\(facing.glyph)  this frame is boxed in on its own — a single frame, not a shot"))
                return
            }
            switch facing {
            case .left:
                show(closed ? L("] 落在这一帧后面：「\(info.label)」闭合了，这是它的最后一帧",
                                "]  \(info.label) closed — this is its last frame")
                            : L("] 落在这一帧后面。它前面还没有朝右的刀 [，这一段没闭合",
                                "]  after this frame — no [ before it yet, still open"))
            case .right:
                show(closed ? L("[ 落在这一帧前面：「\(info.label)」从这一帧开始",
                                "[  \(info.label) starts on this frame")
                            : L("[ 落在这一帧前面：新的一段从这一帧开始，还没收尾",
                                "[  a new segment starts on this frame — not closed yet"))
            }
        case .exists:
            show(facing == .left ? L("这一帧后面已经有一刀朝左的 ] 了", "There is already a ] after this frame")
                                 : L("这一帧前面已经有一刀朝右的 [ 了", "There is already a [ before this frame"))
        case .fixed:
            show(L("片头和片尾那两刀是固定的，这里落不了别的刀", "The cuts at the very start and end are fixed — no other cut can go here"))
        }
    }

    /// 去掉前一刀：这一帧上的，或者它前面最近的那一刀。
    func removeLastKnife() {
        guard let project, player.hasVideo else {
            mergeWithPrevious()
            return
        }
        let start = player.shownFrameStart()
        let tolerance = player.frameDuration * 0.5
        let found = project.lastKnife(uptoFrame: start, next: player.frameStart(after: start),
                                      duration: duration, tolerance: tolerance)
        guard !found.fixed else {
            show(L("前面只剩片头那一刀了，它是固定的，去不掉", "Only the fixed cut at the start is left before here — it can't be removed"))
            return
        }
        removeKnife(found)
    }

    /// 去掉指定的一刀：点了刀上的 ✕，或者按了 ⌫。
    func removeKnife(_ found: Knife) {
        guard !found.fixed, project != nil, workspace != .scenes else { return }
        let tolerance = player.hasVideo ? player.frameDuration * 0.5 : 0.02
        var removed = false
        edit { removed = $0.removeKnife(at: found.t, facing: found.facing, tolerance: tolerance) }
        if hoverKnife != nil { hoverKnife = nil }
        guard removed else { return }
        let at = Timecode.frames(found.t, fps: player.fps)
        show(L("去掉了一刀朝\(found.facing == .left ? "左的 ]" : "右的 [")（在 \(at)）",
               "Removed the \(found.facing == .left ? "]" : "[") at \(at)"))
    }

    // MARK: - 看前后帧

    /// 前后帧里一帧的宽高比：片子自带的黑边不算。
    var frameAspect: CGFloat {
        let ratio = player.aspect * frameCrop.width / max(frameCrop.height, 0.01)
        return min(max(ratio, 0.4), 3.2)
    }

    /// 片子刚打开：看看它是不是自带黑边。
    private func findPictureArea() {
        cropTask?.cancel()
        frameCrop = ThumbnailStore.fullFrame
        guard let asset = player.asset else { return }
        let total = player.duration
        cropTask = Task { [weak self] in
            let area = await ThumbnailStore.pictureArea(of: asset, duration: total)
            guard let self, !Task.isCancelled, self.player.asset === asset else { return }
            self.thumbs.setCrop(area)
            self.frameCrop = area
        }
    }

    /// 前后帧里的帧大一档（+1）或者小一档（-1）。小了一行排得多，大了看得清。
    func changeStripSize(_ direction: Int) {
        let levels = FrameStrip.widths
        let i = levels.firstIndex(of: stripWidth) ?? 1
        let j = min(max(i + direction, 0), levels.count - 1)
        guard levels[j] != stripWidth else { return }
        stripWidth = levels[j]
        store.update { $0.stripWidth = Double(stripWidth) }
    }

    /// 点了前后帧里的某一帧：跳到那一帧上。出了现在能走的范围（标记界面里是这一段）就不动。
    func jumpToFrame(_ start: Double) {
        guard player.hasVideo, stripShown else { return }
        let tolerance = player.frameDuration * 0.5
        guard start >= player.rangeStart - tolerance, start < player.rangeEnd - tolerance else { return }
        player.pause()
        player.seek(to: start)
    }

    /// 按下 V：片子停下，底下换成当前帧和它前后几帧。按着的时候走一步是一帧。
    func beginPeek() {
        guard player.hasVideo, project != nil, workspace != .scenes else { return }
        player.pause()
        peeking = true
    }

    func endPeek() {
        if peeking { peeking = false }
        if hoverKnife != nil { hoverKnife = nil }
    }

    // MARK: - 合并、挪切点

    /// 去掉当前片段开头的切点，和上一个片段合并。
    func mergeWithPrevious() {
        guard let info = currentInfo, info.index > 0 else {
            show(L("这是第一个片段，前面没有可以合并的", "This is the first segment — nothing before it to merge with"))
            return
        }
        let previous = layout.segments[info.index - 1].id
        edit { $0.mergeWithPrevious(id: info.id) }
        if workspace == .annotate { select(nearestWorkable(to: previous), keepTime: true) }
        show(L("和上一个片段合并了", "Merged with the previous segment"))
    }

    func mergeWithNext() {
        guard let info = currentInfo, info.index + 1 < layout.segments.count else {
            show(L("这是最后一个片段，后面没有可以合并的", "This is the last segment — nothing after it to merge with"))
            return
        }
        let next = layout.segments[info.index + 1].id
        edit { $0.mergeWithPrevious(id: next) }
        show(L("和下一个片段合并了", "Merged with the next segment"))
    }

    /// 把当前片段的起点挪到播放头这一帧。
    func trimStartHere() {
        guard let info = currentInfo, player.hasVideo else { return }
        guard info.index > 0 else {
            show(L("第一个片段的起点就是片头，挪不了", "The first segment starts at the head of the film — it can't move"))
            return
        }
        let t = player.shownFrameStart()
        let total = duration
        var ok = false
        edit { ok = $0.moveStart(id: info.id, to: t, duration: total, minGap: self.player.frameDuration * 0.5) }
        show(ok ? L("起点挪到了这一帧：它是这一段的第一帧", "Start moved here — this is now the first frame")
                : L("起点已经在这里了", "The start is already here"))
    }

    /// 把当前片段的终点挪到播放头这一帧：这一帧是它的最后一帧（切点在这一帧后面）。
    func trimEndHere() {
        guard let info = currentInfo, player.hasVideo else { return }
        guard info.index + 1 < layout.segments.count else {
            show(L("最后一个片段的终点就是片尾，挪不了", "The last segment ends at the tail of the film — it can't move"))
            return
        }
        let next = layout.segments[info.index + 1].id
        let t = player.frameStart(after: player.shownFrameStart())
        let total = duration
        var ok = false
        edit { ok = $0.moveStart(id: next, to: t, duration: total, minGap: self.player.frameDuration * 0.5) }
        show(ok ? L("终点挪到了这一帧：它是这一段的最后一帧", "End moved here — this is now the last frame")
                : L("终点已经在这里了", "The end is already here"))
    }

    func setKind(_ id: String, _ kind: SegmentKind) {
        edit { $0.setKind(id: id, kind: kind) }
    }

    func setField(_ id: String, _ path: WritableKeyPath<Segment, String>, _ value: String) {
        edit(key: "field|\(id)|\(path.hashValue)") {
            guard let i = $0.index(of: id) else { return }
            $0.segments[i][keyPath: path] = value
        }
    }

    // MARK: - 镜头内标记

    func marks(in info: SegmentInfo) -> [Mark] {
        (project?.marks ?? []).filter { $0.t >= info.start - 0.0005 && $0.t < info.end - 0.0005 }
    }

    func addMark() {
        guard player.hasVideo, let info = currentInfo else { return }
        let t = min(max(player.shownFrameStart(), info.start), info.end)
        let mark = Mark(t: t)
        edit { $0.marks.append(mark) }
        focusMarkID = mark.id
    }

    func setMarkText(_ id: String, _ text: String) {
        edit(key: "mark|\(id)") {
            guard let i = $0.marks.firstIndex(where: { $0.id == id }) else { return }
            $0.marks[i].text = text
        }
    }

    func deleteMark(_ id: String) {
        edit { $0.marks.removeAll { $0.id == id } }
    }

    // MARK: - 分场

    /// 点一张镜头卡片。按着 Shift 点是连着选到这一张。
    func clickCard(_ id: String, extend: Bool) {
        let list = workable
        if extend, let anchor = selectionAnchor,
           let a = list.firstIndex(where: { $0.id == anchor }), let b = list.firstIndex(where: { $0.id == id }) {
            selection = Set(list[min(a, b)...max(a, b)].map(\.id))
        } else {
            selection = [id]
            selectionAnchor = id
        }
        selectionCursor = id
        guard let info = layout.info(for: id) else { return }
        currentID = id
        selectedSceneID = layout.scene(of: info)?.startID
        applyRange()
        if player.hasVideo {
            player.pause()
            player.seek(to: info.start)
        }
    }

    func selectScene(_ startID: String) {
        guard let scene = layout.scene(startID: startID) else { return }
        selectedSceneID = startID
        let members = layout.segments[scene.range].filter { $0.seg.kind != .uncut }
        selection = Set(members.map(\.id))
        selectionAnchor = members.first?.id
        selectionCursor = members.first?.id
        currentID = members.first?.id ?? currentID
        applyRange()
        if player.hasVideo {
            player.pause()
            player.seek(to: scene.start)
        }
    }

    /// 把选中的镜头归成一场。
    func groupSelection() {
        let indexes = selection.compactMap { layout.info(for: $0)?.index }.sorted()
        guard let a = indexes.first, let b = indexes.last else {
            show(L("先选中要归成一场的镜头：点第一个，按着 Shift 点最后一个", "Select the shots first: click the first one, Shift-click the last"))
            return
        }
        // 中间夹着的片段一并算进这一场，保证是连续的一段
        let ids = layout.segments[a...b].map(\.id)
        let first = ids[0]
        var ok = false
        edit { ok = $0.groupScene(ids: ids) }
        guard ok else { return }
        selectScene(first)
        focusSceneTitle += 1
    }

    func ungroupScene() {
        guard let scene = layout.scene(startID: selectedSceneID), scene.isReal else {
            show(L("先点一下要取消的那一场", "Click the scene you want to dissolve first"))
            return
        }
        edit { $0.ungroupScene(startID: scene.startID) }
        show(L("取消了这一场，里面的镜头回到「还没分场」", "Scene dissolved — its shots are back under “No scene yet”"))
    }

    /// 新的一场从选中的这个镜头开始。
    func startSceneAtSelection() {
        guard let id = selectionAnchor ?? selection.first, layout.info(for: id) != nil else { return }
        edit { $0.toggleSceneStart(id: id) }
        if let info = layout.info(for: id) {
            selectedSceneID = layout.scene(of: info)?.startID
            applyRange()
        }
    }

    func toggleAct() {
        guard let scene = layout.scene(startID: selectedSceneID) else { return }
        edit { $0.toggleActStart(sceneStartID: scene.startID) }
    }

    func setSceneTitle(_ startID: String, _ title: String) {
        edit(key: "scene-title|\(startID)") { $0.setScene(startID: startID, title: title) }
    }

    func setSceneNote(_ startID: String, _ note: String) {
        edit(key: "scene-note|\(startID)") { $0.setScene(startID: startID, note: note) }
    }

    func setActTitle(_ startID: String, _ title: String) {
        edit(key: "act-title|\(startID)") { $0.setAct(sceneStartID: startID, title: title) }
    }

    // MARK: - 导出、退出

    func exportCSV(to url: URL) {
        guard let project else { return }
        do {
            try Export.csv(project: project, duration: duration, fps: player.fps).write(to: url)
            show(L("表格已导出", "Shot list exported"))
        } catch {
            alert = AlertInfo(title: L("导出失败", "Export failed"), message: error.localizedDescription)
        }
    }

    // MARK: - 工作文件

    /// 导出工作文件：这部片子的工程单独拿出来的一份，给另一台电脑导入用。
    func exportWork(to url: URL) {
        guard let project else { return }
        saveNow()
        do {
            try WorkFile.data(for: project).write(to: url, options: .atomic)
            show(L("工作文件已导出：\(url.lastPathComponent)", "Work file exported: \(url.lastPathComponent)"))
        } catch {
            alert = AlertInfo(title: L("导出失败", "Export failed"), message: error.localizedDescription)
        }
    }

    private func brief(_ project: Project) -> String {
        let shots = project.segments.filter { $0.kind == .shot }.count
        let scenes = project.segments.filter { $0.scene?.real == true }.count
        let formatter = DateFormatter()
        formatter.dateFormat = L("M月d日 HH:mm", "MMM d HH:mm")
        formatter.locale = Locale(identifier: Lang.english ? "en_US" : "zh_CN")
        var parts = [L("\(shots) 个镜头", shots == 1 ? "1 shot" : "\(shots) shots")]
        if scenes > 0 { parts.append(L("\(scenes) 场", scenes == 1 ? "1 scene" : "\(scenes) scenes")) }
        parts.append(formatter.string(from: project.modifiedAt))
        if !project.modifiedBy.isEmpty { parts.append(project.modifiedBy) }
        return parts.joined(separator: "　")
    }

    /// 导入工作文件：先核对它是不是照着这里的影片做的，再问一句，然后用它覆盖现在的内容。
    func importWork(from url: URL) async {
        let name = url.lastPathComponent
        let incoming: Project
        do {
            incoming = try WorkFile.read(Data(contentsOf: url))
        } catch {
            alert = AlertInfo(title: L("打不开这个工作文件", "Can't open this work file"),
                              message: "\(name)\n\n\(error.localizedDescription)")
            return
        }
        // 它不是现在开着的这部片子的：在打开过的工作目录里找它是哪一部的，找到就先开那一部
        if project.map({ !WorkFile.sameFilm(incoming.video, $0.video) }) ?? true,
           let wanted = incoming.video.fingerprint,
           let entry = entries.first(where: { $0.id != project?.id && $0.project.video.fingerprint == wanted }) {
            await openFolder(entry.folder, quiet: true)
        }
        guard let current = project else {
            alert = AlertInfo(
                title: L("先打开这部片子的工作目录", "Open this film's work folder first"),
                message: L("「\(name)」是《\(incoming.title)》的工作文件。先打开放着这部片子影片的文件夹，再把工作文件拖进窗口。",
                           "“\(name)” is a work file for “\(incoming.title)”. Open the folder holding that film's video first, then drop the work file into the window."))
            return
        }
        guard player.hasVideo else {
            alert = AlertInfo(
                title: L("这里还没有影片，没法核对", "There is no video here to check against"),
                message: L("导入前要核对工作文件是不是照着同一个影片做的。先把《\(current.title)》的影片放进工作目录，或者拖进窗口。",
                           "Before importing, the work file is checked against the video. Put the video of “\(current.title)” into the work folder first, or drop it into the window."))
            return
        }
        switch WorkFile.judge(incoming: incoming, current: current) {
        case .otherFilm:
            let theirs = describe(name: incoming.video.name, size: incoming.video.size, duration: incoming.video.duration)
            let mine = describe(name: current.video.name, size: current.video.size, duration: current.video.duration)
            alert = AlertInfo(
                title: L("这个工作文件不是照着这里的影片做的", "This work file was made with a different video"),
                message: L("""
                工作文件用的影片：\(theirs)
                这里的影片：\(mine)

                两台电脑要用同一个影片文件，切点和标记才对得上。没有导入。
                """, """
                The work file's video: \(theirs)
                The video here: \(mine)

                Both Macs need the very same video file for the cuts and notes to line up. Nothing was imported.
                """))
        case .identical:
            show(L("工作文件和现在的内容一样，不用导入", "The work file is identical to what is here — nothing to import"))
        case .ready(let older):
            var message = L("""
            工作文件：\(brief(incoming))
            现在的：　\(brief(current))

            导入是覆盖：现在的内容会整个换成工作文件里的。
            """, """
            Work file: \(brief(incoming))
            Here now:  \(brief(current))

            Importing overwrites: what is here now is replaced entirely by the work file.
            """)
            if older {
                message += L("\n\n注意：工作文件比现在的内容旧。", "\n\nNote: the work file is older than what is here now.")
            }
            if mode != .local, sync.remote != nil {
                message += L("\n同步以后，别的电脑上也会变成这样。", "\nAfter syncing, the other Macs get this too.")
            }
            message += L("\n覆盖前会自动留一份备份，导入后也可以按 ⌘Z 撤回。",
                         "\nA backup is kept automatically, and ⌘Z right after importing takes it back.")
            alert = AlertInfo(
                title: L("用这个工作文件覆盖《\(current.title)》现在的内容？", "Overwrite “\(current.title)” with this work file?"),
                message: message,
                primary: L("取消", "Cancel"),
                secondary: L("覆盖", "Overwrite"),
                secondaryAction: { [weak self] in self?.applyWork(incoming) })
        }
    }

    /// 点了「覆盖」：留一份备份，然后把内容换成工作文件里的。这一下可以撤销。
    func applyWork(_ incoming: Project) {
        guard let current = project, let folder else { return }
        saveNow()
        // 备份放在工作目录的「备份」文件夹里（它自己也是工作文件，能再导回来）；那里写不了就放在这台电脑的备份里
        let backupName = WorkFile.backupName(title: current.title)
        var saved: URL?
        var inFolder = true
        for place in [folder.appendingPathComponent(WorkFile.backupFolder), AppPaths.backups] {
            do {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                let file = place.appendingPathComponent(backupName)
                try WorkFile.data(for: current).write(to: file, options: .atomic)
                saved = file
                break
            } catch {
                inFolder = false
            }
        }
        guard let saved else {
            alert = AlertInfo(title: L("没能备份现在的内容，所以没有导入", "What is here couldn't be backed up, so nothing was imported"),
                              message: folder.path)
            return
        }
        undoStack.append((current.segments, current.marks))
        if undoStack.count > 300 { undoStack.removeFirst() }
        redoStack = []
        lastEditKey = nil
        apply(WorkFile.adopted(incoming, over: current))
        saveNow()
        reloadEntries()
        show(inFolder
            ? L("已经换成工作文件里的内容。⌘Z 可以撤回；原来的内容在工作目录的「\(WorkFile.backupFolder)」里",
                "Now showing the work file's content. ⌘Z takes it back; what was here is in “\(WorkFile.backupFolder)” inside the work folder")
            : L("已经换成工作文件里的内容。⌘Z 可以撤回；原来的内容备份在：\(saved.path)",
                "Now showing the work file's content. ⌘Z takes it back; what was here is backed up at: \(saved.path)"))
    }

    /// 退出前马上能做完的事：停下、记住看到哪、存盘。
    func saveForQuit() {
        player.pause()
        if let project, player.hasVideo {
            store.update { $0.positions[project.id] = player.time }
        }
        saveNow(force: true)
    }

    /// 同步时写进历史里的一句话。
    func commitMessage() -> String {
        if let project {
            let shots = layout.segments.filter { $0.seg.kind == .shot }.count
            return "\(project.title)：\(shots) 个镜头（\(deviceName)）"
        }
        return "工程更新（\(deviceName)）"
    }
}
