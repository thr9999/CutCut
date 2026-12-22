import Foundation

/// 时间的几种写法。
public enum Timecode {
    /// 0:47:10 / 4:05
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// 带帧号：00:47:10:04
    public static func frames(_ seconds: Double, fps: Double) -> String {
        let t = max(0, seconds)
        // 帧的起点换算下来常常比整秒少一丁点（3.9999999）：那是下一秒的第 0 帧，不是这一秒的「第 24 帧」
        let whole = Int((t + (fps > 0 ? 0.001 / fps : 0)).rounded(.down))
        let frame = fps > 0 ? Int((max(0, t - Double(whole)) * fps + 0.001).rounded(.down)) : 0
        return String(format: "%02d:%02d:%02d:%02d", whole / 3600, (whole % 3600) / 60, whole % 60, frame)
    }

    /// 时长：7.8 秒 / 1 分 12 秒 / 2 小时 3 分
    public static func length(_ seconds: Double) -> String {
        let t = max(0, seconds)
        if t < 60 { return String(format: L("%.1f 秒", "%.1fs"), t) }
        let s = Int(t.rounded())
        if s < 3600 { return L("\(s / 60) 分 \(s % 60) 秒", "\(s / 60)m \(s % 60)s") }
        return L("\(s / 3600) 小时 \((s % 3600) / 60) 分", "\(s / 3600)h \((s % 3600) / 60)m")
    }
}

/// 导出镜头表（CSV，Excel 和 Numbers 都能直接打开）。
public enum Export {
    public static var columns: [String] {
        Lang.english
            ? ["Act", "Scene", "Scene title", "Shot", "ID", "Type", "Start", "End", "Length (s)",
               "Size", "Angle", "Movement", "Transition in", "Description", "Sound / dialogue", "Notes", "Markers"]
            : ["幕", "场号", "场名", "镜号", "编号", "类型", "开始", "结束", "时长（秒）",
               "景别", "角度", "运镜", "进入方式", "描述", "声音或台词", "备注", "镜头内标记"]
    }

    public static func csv(project: Project, duration: Double, fps: Double) -> Data {
        let layout = project.layout(duration: duration)
        var rows: [[String]] = [columns]
        for info in layout.segments where info.seg.kind != .uncut {
            let scene = layout.scene(of: info)
            let marks = project.marks.filter { $0.t >= info.start && $0.t < info.end }
                .map { "\(Timecode.clock($0.t - info.start)) \($0.text)" }.joined(separator: "\n")
            let act: String
            if let n = scene?.actNumber {
                let name = L("第 \(n) 幕", "Act \(n)")
                act = (scene?.actTitle.isEmpty ?? true) ? name : "\(name) \(scene!.actTitle)"
            } else {
                act = ""
            }
            rows.append([
                act,
                info.sceneNumber.map(String.init) ?? "",
                scene?.marker.title ?? "",
                info.shotInScene.map(String.init) ?? "",
                info.label,
                info.seg.kind.label,
                Timecode.frames(info.start, fps: fps),
                Timecode.frames(info.end, fps: fps),
                String(format: "%.2f", info.duration),
                Terms.shown(info.seg.size), Terms.shown(info.seg.angle),
                Terms.shown(info.seg.move), Terms.shown(info.seg.entry),
                info.seg.desc, info.seg.sound, info.seg.note, marks,
            ])
        }
        let text = rows.map { $0.map(quote).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
        // 开头加 BOM，Excel 才会按 UTF-8 读中文
        return Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)
    }

    private static func quote(_ field: String) -> String {
        guard field.contains(where: { ",\"\n\r".contains($0) }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
