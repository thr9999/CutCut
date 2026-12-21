import Foundation

/// 片库里的一部片子：一个文件夹，里面一个「工程.json」。
public struct ProjectEntry: Identifiable, Equatable, Sendable {
    public var folder: URL
    public var project: Project
    public var id: String { project.id }

    public init(folder: URL, project: Project) {
        self.folder = folder
        self.project = project
    }
}

public enum LibraryError: Error, LocalizedError {
    case unreadable(String)
    case newerFormat(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            return L("《\(name)》的工程文件读不懂，为了不把它覆盖掉，没有打开。",
                     "The project file of “\(name)” can't be read. It was not opened, so nothing gets overwritten.")
        case .newerFormat(let name):
            return L("《\(name)》是用更新版本的 CutCut 保存的，请先更新这台电脑上的 CutCut。",
                     "“\(name)” was saved by a newer version of CutCut. Please update CutCut on this Mac first.")
        }
    }
}

/// 片库：一个文件夹，每部片子一个子文件夹。这个文件夹就是同步到 GitHub 的内容。
public final class ProjectLibrary: @unchecked Sendable {
    public static let fileName = "工程.json"
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func ensureRoot() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: 读写

    /// 写出来的文件每次字段顺序都一样，没改内容就不会产生差异。
    public static func encode(_ project: Project) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(project)
        data.append(0x0A)
        return data
    }

    public static func decode(_ data: Data, name: String = "") throws -> Project {
        struct Head: Decodable { var format: Int }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let head = try? decoder.decode(Head.self, from: data) else {
            throw LibraryError.unreadable(name)
        }
        if head.format > Project.currentFormat { throw LibraryError.newerFormat(name) }
        do {
            return try decoder.decode(Project.self, from: data)
        } catch {
            throw LibraryError.unreadable(name)
        }
    }

    public func fileURL(in folder: URL) -> URL {
        folder.appendingPathComponent(ProjectLibrary.fileName)
    }

    public func load(folder: URL) throws -> Project {
        let name = folder.lastPathComponent
        guard let data = try? Data(contentsOf: fileURL(in: folder)) else {
            throw LibraryError.unreadable(name)
        }
        return try ProjectLibrary.decode(data, name: name)
    }

    /// 内容没变就不写盘（不碰文件，就不会有多余的同步）。
    @discardableResult
    public func save(_ project: Project, in folder: URL) throws -> Bool {
        let data = try ProjectLibrary.encode(project)
        let url = fileURL(in: folder)
        if let old = try? Data(contentsOf: url), old == data { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return true
    }

    /// 片库里所有读得懂的工程，以及读不懂的文件夹名。
    public func list() -> (entries: [ProjectEntry], unreadable: [String]) {
        var entries: [ProjectEntry] = []
        var bad: [String] = []
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])) ?? []
        for folder in folders {
            guard fm.fileExists(atPath: fileURL(in: folder).path) else { continue }
            if let project = try? load(folder: folder) {
                entries.append(ProjectEntry(folder: folder, project: project))
            } else {
                bad.append(folder.lastPathComponent)
            }
        }
        entries.sort { $0.project.title.localizedStandardCompare($1.project.title) == .orderedAscending }
        return (entries, bad)
    }

    // MARK: 新建、删除

    public static func safeFolderName(_ title: String) -> String {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for bad in ["/", ":", "\\"] { name = name.replacingOccurrences(of: bad, with: "-") }
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? L("未命名", "Untitled") : name
    }

    public func folderExists(named name: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path)
    }

    /// 没被占用的文件夹名：七武士、七武士 2、七武士 3…
    public func freeFolderName(for title: String) -> String {
        let base = ProjectLibrary.safeFolderName(title)
        if !folderExists(named: base) { return base }
        var n = 2
        while folderExists(named: "\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    /// 把一个新工程放进片库。同名时文件夹和片名都加上序号。
    public func add(_ project: Project) throws -> ProjectEntry {
        try ensureRoot()
        var project = project
        let name = freeFolderName(for: project.title)
        if name != ProjectLibrary.safeFolderName(project.title) { project.title = name }
        let folder = root.appendingPathComponent(name)
        try save(project, in: folder)
        return ProjectEntry(folder: folder, project: project)
    }

    public func trash(_ entry: ProjectEntry) throws {
        try FileManager.default.trashItem(at: entry.folder, resultingItemURL: nil)
    }
}
