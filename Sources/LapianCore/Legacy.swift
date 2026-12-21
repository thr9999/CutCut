import Foundation

/// 读旧软件（拉片 1）的「拉片数据/片名/记录.json」，转成新工程。旧文件不动。
public enum Legacy {
    public static let recordName = "记录.json"

    public struct Imported: Sendable {
        public var project: Project
        public var position: Double?
        public var videoCandidates: [URL]   // 旧记录里留下的影片路径线索
    }

    struct Record: Decodable {
        struct Cut: Decodable {
            var id: String
            var t: Double
            var note: String?
            var scene: Marker?
            var act: Marker?
        }
        var version: Int?
        var video: String?
        var videoRelative: String?
        var duration: Double?
        var position: Double?
        var cuts: [Cut]?
    }

    /// 旧数据文件夹里有哪些片子。
    public static func folders(in dataRoot: URL) -> [URL] {
        let fm = FileManager.default
        let all = (try? fm.contentsOfDirectory(at: dataRoot, includingPropertiesForKeys: nil,
                                               options: [.skipsHiddenFiles])) ?? []
        return all.filter { fm.fileExists(atPath: $0.appendingPathComponent(recordName).path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// 旧软件没有「未闭合」的概念，切点也没有朝向：
    /// 超过 longUncut 秒的片段当作还没切好的部分，其余的两边补上刀，算闭合的镜头。
    public static func load(folder: URL, dataRoot: URL, deviceName: String,
                            longUncut: Double = 180) throws -> Imported {
        let title = folder.lastPathComponent
        let url = folder.appendingPathComponent(recordName)
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              let cuts = record.cuts?.sorted(by: { $0.t < $1.t }), !cuts.isEmpty else {
            throw LibraryError.unreadable(title)
        }

        var segments: [Segment] = []
        for (i, cut) in cuts.enumerated() {
            let end = i + 1 < cuts.count ? cuts[i + 1].t : (record.duration ?? cut.t)
            var seg = Segment(id: cut.id, t: cut.t, kind: end - cut.t > longUncut ? .uncut : .shot)
            seg.desc = cut.note ?? ""
            seg.scene = cut.scene
            seg.act = cut.act
            segments.append(seg)
        }

        let videoName = record.video.map { ($0 as NSString).lastPathComponent }
            ?? record.videoRelative.map { ($0 as NSString).lastPathComponent }
            ?? title
        var candidates: [URL] = []
        if let v = record.video { candidates.append(URL(fileURLWithPath: v)) }
        if let r = record.videoRelative {
            candidates.append(dataRoot.appendingPathComponent(r).standardizedFileURL)
        }
        candidates.append(dataRoot.deletingLastPathComponent()
            .appendingPathComponent("影片").appendingPathComponent(videoName))

        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? Date()
        // 两台电脑各自导入同一份旧记录，得到的是同一个工程 id，同步时能对上
        let project = Project(
            id: "legacy-" + cuts[0].id, title: title,
            video: VideoRef(name: videoName, duration: record.duration),
            segments: Project.knivesFromKinds(segments), modifiedAt: modified, modifiedBy: deviceName)
        return Imported(project: project, position: record.position, videoCandidates: candidates)
    }
}
