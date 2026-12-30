import Foundation

/// 一栏里按先后排的一串说法。
/// 景别、角度、运镜常常在一个镜头里变：人走到跟前，全景成了近景；先不动，后来摇了。
/// 这时候不另外打字，把先后的几个词接起来，存成「全景→近景」。
/// 只有一个词的时候，存的和以前一模一样，所以旧工程、旧版本都认得。
public enum Chain {
    /// 接在两段中间的箭头。
    public static let arrow = "→"
    /// 归不进这些词的时候用的记号。存进工程的是这个词，界面和表格上画成 beyondSign。
    public static let beyond = "无法描述"
    public static let beyondSign = "∿"

    /// 拆成一段一段。
    public static func stages(_ value: String) -> [String] {
        value.components(separatedBy: arrow)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// 接回去。挨着的两段一样就并成一段：没有变，就不算过渡。
    public static func join(_ stages: [String]) -> String {
        var out: [String] = []
        for stage in stages where !stage.isEmpty && stage != out.last { out.append(stage) }
        return out.joined(separator: arrow)
    }

    /// 点了一个词。
    /// 平时改的是最后一段：换成这个词；点的就是它自己，去掉这一段。
    /// then 为真（先点了箭头，或者按着 ⇧ 点）是往后接一段。
    public static func pick(_ value: String, _ option: String, then: Bool) -> String {
        var list = stages(value)
        guard !list.isEmpty else { return option }
        if then {
            list.append(option)
        } else if list.last == option {
            list.removeLast()
        } else {
            list[list.count - 1] = option
        }
        return join(list)
    }

    /// 去掉第几段。
    public static func remove(_ value: String, at index: Int) -> String {
        var list = stages(value)
        guard list.indices.contains(index) else { return value }
        list.remove(at: index)
        return join(list)
    }

    /// 按键轮着换最后一段。
    /// 只有一段的时候会轮到「空」；后面接上去的段不会（要去掉它用 retract），也跳过和前一段一样的词。
    public static func cycle(_ value: String, options: [String], backward: Bool) -> String {
        var list = stages(value)
        var all = options
        if list.count >= 2 {
            let previous = list[list.count - 2]
            all.removeAll { $0 == previous }
        } else {
            all.insert("", at: 0)
        }
        guard !all.isEmpty else { return value }
        let current = list.last ?? ""
        // 现在这个词不在表里（以前手写的）：从头开始轮
        let start = all.firstIndex(of: current) ?? (all[0].isEmpty ? 0 : (backward ? 0 : -1))
        let next = all[((start + (backward ? -1 : 1)) % all.count + all.count) % all.count]
        if list.isEmpty {
            list = [next]
        } else {
            list[list.count - 1] = next
        }
        return join(list)
    }

    /// 按键往后接一段：先接上词表里排在最后一段后面的那个词，再用轮换去挑。
    public static func extend(_ value: String, options: [String]) -> String {
        let list = stages(value)
        guard let last = list.last, !options.isEmpty else { return value }
        let next = options[((options.firstIndex(of: last) ?? -1) + 1) % options.count]
        return join(list + [next])
    }

    /// 退掉最后一段（至少留一段）。
    public static func retract(_ value: String) -> String {
        let list = stages(value)
        guard list.count >= 2 else { return value }
        return join(Array(list.dropLast()))
    }
}
