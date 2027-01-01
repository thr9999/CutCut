import Foundation

/// 软件怎么用，第一次打开时选一次，记在这台电脑上。
/// - online：一部片子一个 git 仓库，连着远程仓库，自动同步。
/// - local：不联网、不碰 git。换电脑时导出一个工作文件带过去。
public enum UseMode: String, Sendable, CaseIterable {
    case online
    case local
}

/// 工作文件：一部片子的工程单独拿出来的一份（七武士.cutcut），内容和「工程.json」一样。
/// 在另一台电脑上导入它，就是用它覆盖那边的内容。
public enum WorkFile {
    public static let ext = "cutcut"

    public static func isWorkFile(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == ext
    }

    public enum ReadError: Error, LocalizedError, Equatable {
        case unreadable     // 不是工作文件，或者坏了
        case newer          // 更新版本的 CutCut 导出的

        public var errorDescription: String? {
            switch self {
            case .unreadable:
                return L("这不是 CutCut 的工作文件，或者文件坏了。", "This is not a CutCut work file, or the file is damaged.")
            case .newer:
                return L("这个工作文件是用更新版本的 CutCut 导出的，请先更新这台电脑上的 CutCut。",
                         "This work file was exported by a newer version of CutCut. Please update CutCut on this Mac first.")
            }
        }
    }

    public static func read(_ data: Data) throws -> Project {
        do {
            return try ProjectLibrary.decode(data)
        } catch LibraryError.newerFormat {
            throw ReadError.newer
        } catch {
            throw ReadError.unreadable
        }
    }

    public static func data(for project: Project) throws -> Data {
        try ProjectLibrary.encode(project)
    }

    /// 是不是照着同一个影片做的。两边都认过影片的看指纹（完整校验都做过的，也要一样）；
    /// 有一边还没认过影片（旧软件带过来的），看时长。
    public static func sameFilm(_ a: VideoRef, _ b: VideoRef) -> Bool {
        if let x = a.fingerprint, let y = b.fingerprint {
            if x != y { return false }
        } else if let x = a.duration, let y = b.duration, abs(x - y) > 1 {
            return false
        }
        if let x = a.fullHash, let y = b.fullHash, x != y { return false }
        return true
    }

    public enum Verdict: Equatable, Sendable {
        case otherFilm              // 照着另一个影片做的：不能导入
        case identical              // 和现在的内容一样：不用导入
        case ready(older: Bool)     // 可以导入。older：工作文件比现在的内容旧
    }

    public static func judge(incoming: Project, current: Project) -> Verdict {
        guard sameFilm(incoming.video, current.video) else { return .otherFilm }
        if adopted(incoming, over: current) == current { return .identical }
        return .ready(older: incoming.modifiedAt < current.modifiedAt)
    }

    /// 导入以后的工程：内容全换成工作文件里的；这个工作目录是哪一个、认的是哪个影片文件，不变。
    public static func adopted(_ incoming: Project, over current: Project) -> Project {
        var next = incoming
        next.id = current.id
        if current.video.fingerprint != nil { next.video = current.video }
        next.normalize()
        return next
    }

    /// 导入前把现在的内容留一份：放在工作目录的「备份」文件夹里，它自己也是一个工作文件，能再导回来。
    public static let backupFolder = "备份"

    public static func backupName(title: String, at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(ProjectLibrary.safeFolderName(title)) \(formatter.string(from: date)).\(ext)"
    }
}
