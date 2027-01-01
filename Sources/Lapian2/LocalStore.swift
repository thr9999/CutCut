import Foundation
import LapianCore

/// 各种位置。
enum AppPaths {
    static let env = ProcessInfo.processInfo.environment

    /// 只属于这台电脑、不同步的东西（同步钥匙、本机状态、冲突备份）。
    static let home: URL = {
        if let custom = env["LAPIAN_HOME"], !custom.isEmpty { return URL(fileURLWithPath: custom) }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Lapian2")
    }()

    static var stateFile: URL { home.appendingPathComponent("本机状态.json") }
    static var keyFile: URL { home.appendingPathComponent("sync_key") }
    static var knownHosts: URL { home.appendingPathComponent("known_hosts") }
    static var backups: URL { home.appendingPathComponent("备份") }

    /// 应用所在的文件夹。刚下载、还没挪过位置的应用会被系统「转移」到别处运行，这时拿不到。
    static let appFolder: URL? = {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app", !bundle.path.contains("/AppTranslocation/") else { return nil }
        return bundle.deletingLastPathComponent()
    }()

    /// 以前的片库：应用旁边的「拉片工程」文件夹。现在一部片子一个工作目录，这里只用来把旧工程带过去。
    static func defaultLibrary() -> URL {
        if let custom = env["LAPIAN_LIBRARY"], !custom.isEmpty { return URL(fileURLWithPath: custom) }
        if let folder = appFolder, FileManager.default.isWritableFile(atPath: folder.path) {
            return folder.appendingPathComponent("拉片工程")
        }
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        return movies.appendingPathComponent("拉片").appendingPathComponent("拉片工程")
    }

    /// 旧软件的数据：应用旁边的「拉片数据」。
    static func legacyRoot() -> URL? {
        if let custom = env["LAPIAN_LEGACY"], !custom.isEmpty { return URL(fileURLWithPath: custom) }
        guard let url = appFolder?.appendingPathComponent("拉片数据"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// 应用旁边的「影片」文件夹，找片源时先看这里。
    static func siblingVideos() -> URL? {
        if let custom = env["LAPIAN_VIDEOS"], !custom.isEmpty { return URL(fileURLWithPath: custom) }
        return appFolder?.appendingPathComponent("影片")
    }

    static var defaultDeviceName: String {
        Host.current().localizedName ?? L("这台电脑", "This Mac")
    }
}

/// 只属于这台电脑的状态。影片在哪、上次看到哪，都不进同步。
struct LocalState: Codable {
    var workDirs: [String] = []                 // 打开过的工作目录，最近的在前
    var lastWorkDir: String?                    // 上次开着的工作目录，下次启动接着开
    var libraryPath: String?
    var deviceName: String?
    var lastProjectID: String?
    var lastWorkspace: Int?
    var zoomSeconds: Double?
    var stripWidth: Double?                     // 看前后帧时一帧画多宽
    var reverseScrub: Bool?
    var english: Bool?                          // 界面用英文
    var useMode: String?                        // 这台电脑怎么用：online 联网同步，local 本地使用。第一次打开时选
    var videoPaths: [String: String] = [:]      // 工程 id → 这台电脑上的影片路径
    var positions: [String: Double] = [:]       // 工程 id → 上次的播放位置
    var legacyHints: [String: [String]] = [:]   // 工程 id → 旧记录里留下的影片路径线索
    var importedLegacy: [String] = []           // 已经导入过的旧记录
    var searchFolders: [String] = []            // 打开过影片的文件夹，找片源时会看
    var verifiedFull: [String: String] = [:]    // 工程 id → 通过全量校验的文件（路径|大小|修改时间）

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workDirs = try c.decodeIfPresent([String].self, forKey: .workDirs) ?? []
        lastWorkDir = try c.decodeIfPresent(String.self, forKey: .lastWorkDir)
        libraryPath = try c.decodeIfPresent(String.self, forKey: .libraryPath)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName)
        lastProjectID = try c.decodeIfPresent(String.self, forKey: .lastProjectID)
        lastWorkspace = try c.decodeIfPresent(Int.self, forKey: .lastWorkspace)
        zoomSeconds = try c.decodeIfPresent(Double.self, forKey: .zoomSeconds)
        stripWidth = try c.decodeIfPresent(Double.self, forKey: .stripWidth)
        reverseScrub = try c.decodeIfPresent(Bool.self, forKey: .reverseScrub)
        english = try c.decodeIfPresent(Bool.self, forKey: .english)
        useMode = try c.decodeIfPresent(String.self, forKey: .useMode)
        videoPaths = try c.decodeIfPresent([String: String].self, forKey: .videoPaths) ?? [:]
        positions = try c.decodeIfPresent([String: Double].self, forKey: .positions) ?? [:]
        legacyHints = try c.decodeIfPresent([String: [String]].self, forKey: .legacyHints) ?? [:]
        importedLegacy = try c.decodeIfPresent([String].self, forKey: .importedLegacy) ?? []
        searchFolders = try c.decodeIfPresent([String].self, forKey: .searchFolders) ?? []
        verifiedFull = try c.decodeIfPresent([String: String].self, forKey: .verifiedFull) ?? [:]
    }
}

@MainActor
final class LocalStore {
    private(set) var state = LocalState()

    init() {
        if let data = try? Data(contentsOf: AppPaths.stateFile),
           let loaded = try? JSONDecoder().decode(LocalState.self, from: data) {
            state = loaded
        }
    }

    func update(_ change: (inout LocalState) -> Void) {
        change(&state)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(state) else { return }
        try? FileManager.default.createDirectory(at: AppPaths.home, withIntermediateDirectories: true)
        try? data.write(to: AppPaths.stateFile, options: .atomic)
    }
}
