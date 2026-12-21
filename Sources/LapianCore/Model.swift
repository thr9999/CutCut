import Foundation

// MARK: - 片段

/// 一刀的朝向。刀都落在两帧之间，朝向说的是它「护着」哪一边：
/// 朝右的刀「[」落在一帧的前面——这一帧是后面那一段的第一帧；
/// 朝左的刀「]」落在一帧的后面——这一帧是前面那一段的最后一帧。
/// 片头固定有一刀朝右，片尾固定有一刀朝左。
public enum Facing: String, Sendable, Codable {
    case left, right

    public var opposite: Facing { self == .left ? .right : .left }
    /// 写出来的样子。
    public var glyph: String { self == .left ? "]" : "[" }
}

/// 落在片子上的一刀。
public struct Knife: Equatable, Sendable {
    public let t: Double        // 落在哪两帧之间：后一帧开始的时间
    public let facing: Facing
    public let fixed: Bool      // 片头、片尾那两刀，去不掉也改不了

    public init(t: Double, facing: Facing, fixed: Bool = false) {
        self.t = t
        self.facing = facing
        self.fixed = fixed
    }
}

/// 一个片段被两边的刀围成什么样。
public enum SegmentState: Sendable {
    case closed   // [ … ]  左边的刀朝右、右边的刀朝左：闭合了，是一个镜头
    case gap      // ] … [  两边的刀都背对着它：夹在两个镜头之间的间隔
    case open     // [ … [ 或 ] … ]  只有一边的刀朝着它：还没闭合
}

/// 片段的类型。闭合的片段默认是镜头，也可以在第二步改成别的；
/// 只框住一帧的闭合片段不是镜头，是「独立帧」；
/// 没闭合的片段不能选类型，由软件自己管。
public enum SegmentKind: String, CaseIterable, Sendable {
    case shot        // 镜头
    case transition  // 转场
    case title       // 片头片尾
    case blank       // 字幕或黑场
    case single      // 独立帧：被两把刀单独框起来的一帧，不算镜头
    case gap         // 两个镜头之间的间隔（还没说它是什么）
    case uncut       // 还没闭合

    public var label: String {
        switch self {
        case .shot: return L("镜头", "Shot")
        case .transition: return L("转场", "Transition")
        case .title: return L("片头片尾", "Titles")
        case .blank: return L("字幕或黑场", "Text / black")
        case .single: return L("独立帧", "Single frame")
        case .gap: return L("间隔", "Gap")
        case .uncut: return L("未闭合", "Open")
        }
    }

    /// 第二步里可以选的类型：闭合的片段可以是镜头；只框住一帧的不是镜头，是独立帧；
    /// 间隔不是镜头，只能说它是哪一种间隔。
    public static func selectable(for state: SegmentState, single: Bool = false) -> [SegmentKind] {
        switch state {
        case .closed: return [single ? .single : .shot, .transition, .title, .blank]
        case .gap: return [.gap, .transition, .title, .blank]
        case .open: return []
        }
    }
}

/// 一场 / 一幕的起点标记，挂在这一段的第一个片段上。
/// real=false 表示「还没分场 / 还没分幕」的一段。
public struct Marker: Equatable, Sendable, Codable {
    public var title: String
    public var real: Bool
    public var note: String

    public init(title: String = "", real: Bool, note: String = "") {
        self.title = title
        self.real = real
        self.note = note
    }

    enum CodingKeys: String, CodingKey { case title, real, note, name }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 旧软件把标题叫 name
        title = try c.decodeIfPresent(String.self, forKey: .title)
            ?? c.decodeIfPresent(String.self, forKey: .name) ?? ""
        real = try c.decodeIfPresent(Bool.self, forKey: .real) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(real, forKey: .real)
        if !title.isEmpty { try c.encode(title, forKey: .title) }
        if !note.isEmpty { try c.encode(note, forKey: .note) }
    }
}

/// 一个片段：从 t 开始，到下一个片段的 t 为止。
/// head、tail 记的是围着它的两把刀：head 是它开头有一刀朝右「[」，tail 是它结尾有一刀朝左「]」。
public struct Segment: Equatable, Identifiable, Sendable, Codable {
    public var id: String
    public var t: Double
    public var kind: SegmentKind
    public var head = false
    public var tail = false
    public var size = ""    // 景别
    public var angle = ""   // 角度
    public var move = ""    // 运镜
    public var entry = ""   // 进入方式
    public var desc = ""    // 描述（这个镜头的细节）
    public var sound = ""   // 声音或台词
    public var note = ""    // 备注
    public var scene: Marker?
    public var act: Marker?

    public init(id: String = UUID().uuidString, t: Double, kind: SegmentKind = .shot) {
        self.id = id
        self.t = t
        self.kind = kind
    }

    /// 文字栏目，按界面上的顺序。
    public static let textFields: [WritableKeyPath<Segment, String>] =
        [\.size, \.angle, \.move, \.entry, \.desc, \.sound, \.note]
    /// 合并两个片段时会接在一起的多行栏目。
    static let longFields: [WritableKeyPath<Segment, String>] = [\.desc, \.sound, \.note]

    public var hasContent: Bool {
        Segment.textFields.contains { !self[keyPath: $0].isEmpty }
    }

    public var state: SegmentState {
        if head && tail { return .closed }
        return head || tail ? .open : .gap
    }

    enum CodingKeys: String, CodingKey {
        case id, t, kind, head, tail, size, angle, move, entry, desc, sound, note, scene, act
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        t = try c.decode(Double.self, forKey: .t)
        kind = SegmentKind(rawValue: try c.decodeIfPresent(String.self, forKey: .kind) ?? "shot") ?? .shot
        head = try c.decodeIfPresent(Bool.self, forKey: .head) ?? false
        tail = try c.decodeIfPresent(Bool.self, forKey: .tail) ?? false
        size = try c.decodeIfPresent(String.self, forKey: .size) ?? ""
        angle = try c.decodeIfPresent(String.self, forKey: .angle) ?? ""
        move = try c.decodeIfPresent(String.self, forKey: .move) ?? ""
        entry = try c.decodeIfPresent(String.self, forKey: .entry) ?? ""
        desc = try c.decodeIfPresent(String.self, forKey: .desc) ?? ""
        sound = try c.decodeIfPresent(String.self, forKey: .sound) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        scene = try c.decodeIfPresent(Marker.self, forKey: .scene)
        act = try c.decodeIfPresent(Marker.self, forKey: .act)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(t, forKey: .t)
        try c.encode(kind.rawValue, forKey: .kind)
        if head { try c.encode(true, forKey: .head) }
        if tail { try c.encode(true, forKey: .tail) }
        if !size.isEmpty { try c.encode(size, forKey: .size) }
        if !angle.isEmpty { try c.encode(angle, forKey: .angle) }
        if !move.isEmpty { try c.encode(move, forKey: .move) }
        if !entry.isEmpty { try c.encode(entry, forKey: .entry) }
        if !desc.isEmpty { try c.encode(desc, forKey: .desc) }
        if !sound.isEmpty { try c.encode(sound, forKey: .sound) }
        if !note.isEmpty { try c.encode(note, forKey: .note) }
        try c.encodeIfPresent(scene, forKey: .scene)
        try c.encodeIfPresent(act, forKey: .act)
    }
}

/// 镜头内部的时间点小标记（长镜头里记调度变化用）。t 是全片时间。
public struct Mark: Equatable, Identifiable, Sendable, Codable {
    public var id: String
    public var t: Double
    public var text: String

    public init(id: String = UUID().uuidString, t: Double, text: String = "") {
        self.id = id
        self.t = t
        self.text = text
    }
}

// MARK: - 工程

/// 工程绑定的片源。指纹对不上就不打开（严格模式）。
public struct VideoRef: Equatable, Sendable, Codable {
    public var name: String          // 文件名，只作提示
    public var size: Int64?
    public var duration: Double?
    public var fingerprint: String?  // 抽样指纹
    public var fullHash: String?     // 全量 SHA-256
    public var frame: Double?        // 一帧多长（秒）。认「只框住一帧」的片段要靠它

    public init(name: String, size: Int64? = nil, duration: Double? = nil,
                fingerprint: String? = nil, fullHash: String? = nil, frame: Double? = nil) {
        self.name = name
        self.size = size
        self.duration = duration
        self.fingerprint = fingerprint
        self.fullHash = fullHash
        self.frame = frame
    }
}

/// 一部片子的拉片工程。只存内容；本机的影片路径、播放位置不在这里。
public struct Project: Equatable, Sendable, Codable {
    /// 4：切点有了朝向（片段多了 head、tail）。
    public static let currentFormat = 4

    public var format: Int
    public var id: String
    public var title: String
    public var video: VideoRef
    public var segments: [Segment]
    public var marks: [Mark]
    public var modifiedAt: Date
    public var modifiedBy: String

    public init(id: String = UUID().uuidString, title: String, video: VideoRef,
                segments: [Segment], marks: [Mark] = [], modifiedAt: Date = Date(), modifiedBy: String) {
        self.format = Project.currentFormat
        self.id = id
        self.title = title
        self.video = video
        self.segments = segments
        self.marks = marks
        self.modifiedAt = modifiedAt
        self.modifiedBy = modifiedBy
        normalize()
    }

    enum CodingKeys: String, CodingKey { case format, id, title, video, segments, marks, modifiedAt, modifiedBy }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        video = try c.decode(VideoRef.self, forKey: .video)
        segments = try c.decode([Segment].self, forKey: .segments)
        marks = try c.decodeIfPresent([Mark].self, forKey: .marks) ?? []
        modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        modifiedBy = try c.decodeIfPresent(String.self, forKey: .modifiedBy) ?? ""
        if format < 4 {
            // 以前的切点没有朝向：按当时的类型补上刀
            segments = Project.knivesFromKinds(segments)
            format = 4
        }
        normalize()
    }

    /// 新工程：只有片头、片尾那两刀，整部片子是闭合的一段。
    public static func new(title: String, video: VideoRef, deviceName: String) -> Project {
        Project(title: title, video: video, segments: [Segment(t: 0)], modifiedBy: deviceName)
    }

    /// 给没有朝向的旧切点补上刀，让每个片段保持原来的样子：
    /// 原来切好的片段两边都有刀（闭合）；原来「还没切」的片段只给一边，仍然是未闭合。
    /// 整部片子全是「还没切」时做不到——片尾那一刀是固定的，最后一段会被它闭合。
    public static func knivesFromKinds(_ old: [Segment]) -> [Segment] {
        var segs = old.sorted { ($0.t, $0.id) < ($1.t, $1.id) }
        guard !segs.isEmpty else { return segs }
        let lastCut = segs.lastIndex { $0.kind != .uncut }
        for i in segs.indices {
            if segs[i].kind != .uncut {
                segs[i].head = true
                segs[i].tail = true
            } else if let lastCut, i > lastCut {
                segs[i].head = false     // ] … ]
                segs[i].tail = true
            } else {
                segs[i].head = true      // [ … [
                segs[i].tail = false
            }
        }
        return segs
    }
}

// MARK: - 整理和查找

extension Project {
    /// 把数据整理成约定的样子：按时间排好、第一个片段从 0 开始并带场 / 幕标记、
    /// 片头片尾各有固定的一刀、没有刀的切点不算切点、类型跟着刀走、
    /// 相邻的两段「还没分场」并成一段。
    public mutating func normalize() {
        segments.sort { ($0.t, $0.id) < ($1.t, $1.id) }
        if segments.isEmpty { segments = [Segment(t: 0)] }
        if segments[0].t > 0.0005 {
            if !segments[0].head { segments[0].head = true }
            segments.insert(Segment(t: 0), at: 0)
        } else {
            segments[0].t = 0
        }
        // 起点完全相同的两个片段并成一个
        var i = 1
        while i < segments.count {
            if segments[i].t - segments[i - 1].t < 0.0005 {
                let head = segments[i - 1].head || segments[i].head
                absorb(index: i)
                segments[i - 1].head = head
            } else {
                i += 1
            }
        }
        // 片头固定有一刀朝右，片尾固定有一刀朝左
        segments[0].head = true
        segments[segments.count - 1].tail = true
        // 两边都没有刀的切点不算切点：前后并成一个片段
        i = 1
        while i < segments.count {
            if !segments[i - 1].tail && !segments[i].head {
                absorb(index: i)
            } else {
                i += 1
            }
        }
        // 类型跟着刀走：闭合的是镜头（或者后来改成的别的类型），只框住一帧的是独立帧，
        // 间隔不是镜头，没闭合的不算数
        for k in segments.indices {
            let kind = segments[k].kind
            switch segments[k].state {
            case .closed:
                if isSingleFrame(k) {
                    if kind == .shot || kind == .uncut || kind == .gap { segments[k].kind = .single }
                } else if kind == .uncut || kind == .gap || (kind == .single && video.frame != nil) {
                    segments[k].kind = .shot
                }
            case .gap:
                if kind == .uncut || kind == .shot || kind == .single { segments[k].kind = .gap }
            case .open:
                segments[k].kind = .uncut
            }
        }
        if segments[0].scene == nil { segments[0].scene = Marker(real: false) }
        if segments[0].act == nil { segments[0].act = Marker(real: false) }
        var lastReal = segments[0].scene?.real ?? false
        for k in segments.indices.dropFirst() {
            if segments[k].act != nil && segments[k].scene == nil { segments[k].act = nil }
            guard let m = segments[k].scene else { continue }
            let startsRealAct = segments[k].act?.real ?? false
            if !m.real && !lastReal && !startsRealAct {
                segments[k].scene = nil
                segments[k].act = nil
            } else {
                lastReal = m.real
            }
        }
        marks.sort { ($0.t, $0.id) < ($1.t, $1.id) }
        // 存盘时时间只记到秒，这里也只留到秒，存盘前后才完全一样
        modifiedAt = Date(timeIntervalSince1970: modifiedAt.timeIntervalSince1970.rounded(.down))
    }

    /// 内容改过了：记下是谁、什么时候改的。
    public mutating func touch(by deviceName: String) {
        modifiedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        modifiedBy = deviceName
    }

    /// 包含这个时间的片段是第几个。
    public func index(at time: Double) -> Int {
        var lo = 0, hi = segments.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if segments[mid].t <= time + 1e-6 { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    public func index(of id: String) -> Int? {
        segments.firstIndex { $0.id == id }
    }

    /// 第 index 个片段的结束时间。
    public func end(of index: Int, duration: Double) -> Double {
        index + 1 < segments.count ? segments[index + 1].t : max(duration, segments[index].t)
    }

    /// 第 index 个片段是不是「只框住一帧」：两边都有刀，里面只有一帧。
    /// 不知道这部片子一帧多长（还没配上片源）的时候认不出来，算不是。
    public func isSingleFrame(_ index: Int) -> Bool {
        guard let frame = video.frame, frame > 0, segments[index].state == .closed else { return false }
        let end: Double
        if index + 1 < segments.count {
            end = segments[index + 1].t
        } else if let total = video.duration {
            end = total
        } else {
            return false
        }
        return end - segments[index].t < frame * 1.5
    }
}

// MARK: - 落刀、去刀、合并、挪切点

public enum CutResult: Equatable, Sendable {
    case added(String)       // 落了一刀；带的是这一刀右边那个片段的 id
    case exists(String)      // 这里已经有朝向相同的一刀
    case fixed               // 片头、片尾那两刀是固定的，这里落不了别的刀
}

extension Project {
    /// 在 time（两帧之间）落一刀。
    /// 这里本来没有刀：把所在的片段切成两段，文字留在前半段。
    /// 这里已经有一刀朝另一边的：两刀背靠背「][」，前面的闭合、后面的开始。
    @discardableResult
    public mutating func cut(at time: Double, facing: Facing, duration: Double, minGap: Double = 0.02) -> CutResult {
        if time < minGap { return facing == .right ? .exists(segments[0].id) : .fixed }
        if duration - time < minGap {
            return facing == .left ? .exists(segments[segments.count - 1].id) : .fixed
        }
        if let b = boundary(near: time, tolerance: minGap) {
            let id = segments[b].id
            switch facing {
            case .left:
                if segments[b - 1].tail { return .exists(id) }
                segments[b - 1].tail = true
            case .right:
                if segments[b].head { return .exists(id) }
                segments[b].head = true
            }
            normalize()
            return .added(id)
        }
        let i = index(at: time)
        var right = Segment(t: time)
        right.head = facing == .right
        right.tail = segments[i].tail
        segments[i].tail = facing == .left
        segments.insert(right, at: i + 1)
        normalize()
        return .added(right.id)
    }

    /// time 附近的切点是第几个片段的起点（片头不算）。
    public func boundary(near time: Double, tolerance: Double = 0.02) -> Int? {
        let i = index(at: time)
        if i > 0, abs(time - segments[i].t) < tolerance { return i }
        if i + 1 < segments.count, abs(segments[i + 1].t - time) < tolerance { return i + 1 }
        return nil
    }

    /// 现在有哪些刀，从前到后。同一个切点上两刀背靠背时，朝左的在前。
    public func knives(duration: Double) -> [Knife] {
        var out = [Knife(t: 0, facing: .right, fixed: true)]
        for i in segments.indices.dropFirst() {
            if segments[i - 1].tail { out.append(Knife(t: segments[i].t, facing: .left)) }
            if segments[i].head { out.append(Knife(t: segments[i].t, facing: .right)) }
        }
        out.append(Knife(t: max(duration, segments[segments.count - 1].t), facing: .left, fixed: true))
        return out
    }

    /// 和 knives(duration:) 一一对应：每把刀是不是「没配上」。
    /// 没配上，就是它护着的那一段另一头没有朝着它的刀，那一段没闭合：
    /// 朝右的 [ 后面还没等到 ]，或者朝左的 ] 前面没有 [。
    public func unpaired(duration: Double) -> [Bool] {
        var out = [!segments[0].tail]
        for i in segments.indices.dropFirst() {
            if segments[i - 1].tail { out.append(!segments[i - 1].head) }
            if segments[i].head { out.append(!segments[i].tail) }
        }
        out.append(!segments[segments.count - 1].head)
        return out
    }

    /// 单看一把刀是不是没配上。
    public func isUnpaired(_ knife: Knife, duration: Double, tolerance: Double = 0.02) -> Bool {
        switch knife.facing {
        case .right:
            // 它护着后面那一段
            guard let i = knife.t < tolerance ? 0 : boundary(near: knife.t, tolerance: tolerance),
                  segments[i].head else { return false }
            return !segments[i].tail
        case .left:
            // 它护着前面那一段
            let before = duration - knife.t < tolerance ? segments.count - 1
                : boundary(near: knife.t, tolerance: tolerance).map { $0 - 1 }
            guard let i = before, segments[i].tail else { return false }
            return !segments[i].head
        }
    }

    /// time 这条缝里有哪几刀。
    public func knives(at time: Double, duration: Double, tolerance: Double = 0.02) -> [Knife] {
        if time < tolerance { return [Knife(t: 0, facing: .right, fixed: true)] }
        if duration - time < tolerance { return [Knife(t: duration, facing: .left, fixed: true)] }
        guard let b = boundary(near: time, tolerance: tolerance) else { return [] }
        var out: [Knife] = []
        if segments[b - 1].tail { out.append(Knife(t: segments[b].t, facing: .left)) }
        if segments[b].head { out.append(Knife(t: segments[b].t, facing: .right)) }
        return out
    }

    /// 停在一帧上抬刀，默认朝哪边：和前面最近的那一刀相反。
    /// frame 是这一帧开始的时间。「前面」包括紧贴在这一帧前面的那条缝。
    public func defaultFacing(atFrame frame: Double, tolerance: Double = 0.02) -> Facing {
        // 前面最近的切点就是这一帧所在片段的起点；那里两刀都有时，朝右的那一刀更靠后
        segments[index(at: frame + tolerance)].head ? .left : .right
    }

    /// 这一帧上、或者它前面最近的一刀（⌫ 去掉的就是它）。
    /// frame 是这一帧开始的时间，next 是下一帧开始的时间：
    /// 贴在这一帧后面的朝左的刀也算「这一帧上的」。
    public func lastKnife(uptoFrame frame: Double, next: Double, duration: Double,
                          tolerance: Double = 0.02) -> Knife {
        if duration - next >= tolerance, let b = boundary(near: next, tolerance: tolerance),
           segments[b].t > frame + tolerance, segments[b - 1].tail {
            return Knife(t: segments[b].t, facing: .left)
        }
        let i = index(at: frame + tolerance)
        if i == 0 { return Knife(t: 0, facing: .right, fixed: true) }
        return Knife(t: segments[i].t, facing: segments[i].head ? .right : .left)
    }

    /// 去掉一刀。切点上一刀都不剩时，前后两段并成一段。
    @discardableResult
    public mutating func removeKnife(at time: Double, facing: Facing, tolerance: Double = 0.02) -> Bool {
        guard let b = boundary(near: time, tolerance: tolerance) else { return false }
        switch facing {
        case .left:
            guard segments[b - 1].tail else { return false }
            segments[b - 1].tail = false
        case .right:
            guard segments[b].head else { return false }
            segments[b].head = false
        }
        normalize()
        return true
    }

    /// 去掉这个片段开头的切点（上面的刀全去掉），把它并进前一个片段。
    @discardableResult
    public mutating func mergeWithPrevious(id: String) -> Bool {
        guard let i = index(of: id), i > 0 else { return false }
        absorb(index: i)
        normalize()
        return true
    }

    /// 把第 index 个片段并进第 index-1 个，不做整理。
    private mutating func absorb(index i: Int) {
        let cur = segments[i]
        var prev = segments[i - 1]
        prev.tail = cur.tail
        for field in Segment.textFields {
            let a = prev[keyPath: field], b = cur[keyPath: field]
            if a.isEmpty {
                prev[keyPath: field] = b
            } else if !b.isEmpty && b != a && Segment.longFields.contains(field) {
                prev[keyPath: field] = a + "\n" + b
            }
        }
        segments[i - 1] = prev
        // 被并掉的片段如果是一场的开头，这一场改从下一个片段开始
        if let marker = cur.scene, i + 1 < segments.count, segments[i + 1].scene == nil {
            segments[i + 1].scene = marker
            segments[i + 1].act = cur.act
        } else if let act = cur.act, act.real, i + 1 < segments.count,
                  segments[i + 1].scene != nil, segments[i + 1].act == nil {
            segments[i + 1].act = act
        }
        segments.remove(at: i)
    }

    /// 把这个片段的起点（它和前一个片段之间的切点）挪到 time。
    @discardableResult
    public mutating func moveStart(id: String, to time: Double, duration: Double, minGap: Double = 0.02) -> Bool {
        guard let i = index(of: id), i > 0 else { return false }
        let lower = segments[i - 1].t + minGap
        let upper = end(of: i, duration: duration) - minGap
        guard time >= lower, time <= upper else { return false }
        segments[i].t = time
        return true
    }

    /// 改类型。只能改成这个片段选得了的：间隔和独立帧不能改成镜头，没闭合的不能改。
    public mutating func setKind(id: String, kind: SegmentKind) {
        guard let i = index(of: id),
              SegmentKind.selectable(for: segments[i].state, single: isSingleFrame(i)).contains(kind) else { return }
        segments[i].kind = kind
    }
}

// MARK: - 分场、分幕

extension Project {
    /// 把连续的几个片段归成一场。ids 不必排好，但必须是连续的一段。
    @discardableResult
    public mutating func groupScene(ids: [String]) -> Bool {
        let idx = ids.compactMap { index(of: $0) }.sorted()
        guard let a = idx.first, let b = idx.last, idx.count == b - a + 1 else { return false }
        let old = segments[a].scene
        segments[a].scene = Marker(title: old?.real == true ? old!.title : "", real: true,
                                   note: old?.real == true ? old!.note : "")
        if a < b {
            for k in (a + 1)...b {
                segments[k].scene = nil
                segments[k].act = nil
            }
        }
        if b + 1 < segments.count, segments[b + 1].scene == nil {
            segments[b + 1].scene = Marker(real: false)
        }
        normalize()
        return true
    }

    /// 取消这一场，里面的片段回到「还没分场」。
    public mutating func ungroupScene(startID: String) {
        guard let i = index(of: startID), var m = segments[i].scene else { return }
        m.real = false
        m.title = ""
        m.note = ""
        segments[i].scene = m
        normalize()
    }

    /// 新的一场从这个片段开始；它已经是一场的开头时，取消这个开头。
    public mutating func toggleSceneStart(id: String) {
        guard let i = index(of: id) else { return }
        if let m = segments[i].scene, m.real {
            if i == 0 {
                segments[0].scene = Marker(real: false)
            } else {
                segments[i].scene = nil
                segments[i].act = nil
            }
        } else {
            segments[i].scene = Marker(real: true)
        }
        normalize()
    }

    public mutating func setScene(startID: String, title: String? = nil, note: String? = nil) {
        guard let i = index(of: startID), var m = segments[i].scene else { return }
        if let title { m.title = title }
        if let note { m.note = note }
        segments[i].scene = m
    }

    /// 新的一幕从这一场开始；已经是一幕的开头时，取消这个开头。
    public mutating func toggleActStart(sceneStartID: String) {
        guard let i = index(of: sceneStartID), segments[i].scene != nil else { return }
        if let a = segments[i].act, a.real {
            segments[i].act = i == 0 ? Marker(real: false) : nil
        } else {
            segments[i].act = Marker(real: true)
        }
        normalize()
    }

    public mutating func setAct(sceneStartID: String, title: String) {
        guard let i = index(of: sceneStartID), var a = segments[i].act else { return }
        a.title = title
        segments[i].act = a
    }
}

// MARK: - 排好的样子（编号、每一场的范围）

public struct SegmentInfo: Identifiable, Equatable, Sendable {
    public let index: Int
    public let seg: Segment
    public let start: Double
    public let end: Double
    public let sceneIndex: Int
    public let sceneNumber: Int?        // 第几场（只有真正的场才有）
    public let shotInScene: Int?        // 这一场的第几个镜头
    public let globalShot: Int?         // 全片第几个镜头
    public let single: Bool             // 只框住一帧（独立帧，不是镜头）
    public var id: String { seg.id }
    public var duration: Double { max(0, end - start) }
    /// 多长，写给人看的：只框住一帧的写「1 帧」（写成秒就是 0.0 秒，看不出来）。
    public var lengthText: String { single ? L("1 帧", "1 frame") : Timecode.length(duration) }

    /// 简写：分了场是「3-2」，没分场是「镜头 17」，不是镜头就写类型。
    public var label: String {
        guard seg.kind == .shot else { return seg.kind.label }
        if let x = sceneNumber, let y = shotInScene { return "\(x)-\(y)" }
        if let n = globalShot { return L("镜头 \(n)", "Shot \(n)") }
        return L("镜头", "Shot")
    }
}

public struct SceneInfo: Identifiable, Equatable, Sendable {
    public let index: Int
    public let startID: String
    public let marker: Marker
    public let number: Int?            // 第几场；「还没分场」的一段是 nil
    public let startsAct: Bool         // 一幕从这里开始
    public let actNumber: Int?
    public let actTitle: String
    public let range: Range<Int>       // 包含哪些片段（下标）
    public let start: Double
    public let end: Double
    public let shotCount: Int
    public var id: String { startID }
    public var duration: Double { max(0, end - start) }
    public var isReal: Bool { number != nil }
    public var averageShot: Double? { shotCount > 0 ? duration / Double(shotCount) : nil }

    /// 「第 3 场 进村」/「还没分场」
    public var name: String {
        guard let number else { return L("还没分场", "No scene yet") }
        let name = L("第 \(number) 场", "Scene \(number)")
        return marker.title.isEmpty ? name : "\(name) \(marker.title)"
    }
}

public struct Layout: Equatable, Sendable {
    public var segments: [SegmentInfo] = []
    public var scenes: [SceneInfo] = []
    public init() {}

    public func info(for id: String?) -> SegmentInfo? {
        guard let id else { return nil }
        return segments.first { $0.id == id }
    }

    public func scene(of info: SegmentInfo) -> SceneInfo? {
        scenes.indices.contains(info.sceneIndex) ? scenes[info.sceneIndex] : nil
    }

    public func scene(startID: String?) -> SceneInfo? {
        guard let startID else { return nil }
        return scenes.first { $0.startID == startID }
    }

    /// 「第 3 场（进村）第 2 个镜头」这样的完整说法。
    public func fullName(of info: SegmentInfo) -> String {
        guard info.seg.kind == .shot else { return info.seg.kind.label }
        if let x = info.sceneNumber, let y = info.shotInScene, let scene = scene(of: info) {
            let title = scene.marker.title.isEmpty ? "" : L("（\(scene.marker.title)）", " (\(scene.marker.title))")
            return L("第 \(x) 场\(title)第 \(y) 个镜头", "Scene \(x)\(title) · Shot \(y)")
        }
        return info.label
    }
}

extension Project {
    public func layout(duration: Double) -> Layout {
        var out = Layout()
        var sceneNumber = 0, actNumber = 0, globalShot = 0
        var currentActNumber: Int? = nil
        var currentActTitle = ""
        var i = 0
        while i < segments.count {
            var j = i + 1
            while j < segments.count, segments[j].scene == nil { j += 1 }
            let marker = segments[i].scene ?? Marker(real: false)
            var startsAct = false
            if let act = segments[i].act {
                if act.real {
                    actNumber += 1
                    currentActNumber = actNumber
                    currentActTitle = act.title
                    startsAct = true
                } else {
                    currentActNumber = nil
                    currentActTitle = ""
                    startsAct = i != 0
                }
            }
            var number: Int? = nil
            if marker.real {
                sceneNumber += 1
                number = sceneNumber
            }
            var shotInScene = 0
            for k in i..<j {
                let seg = segments[k]
                var y: Int? = nil
                var n: Int? = nil
                if seg.kind == .shot {
                    globalShot += 1
                    n = globalShot
                    shotInScene += 1
                    y = number == nil ? nil : shotInScene
                }
                out.segments.append(SegmentInfo(
                    index: k, seg: seg, start: seg.t, end: end(of: k, duration: duration),
                    sceneIndex: out.scenes.count, sceneNumber: number, shotInScene: y, globalShot: n,
                    single: isSingleFrame(k)))
            }
            out.scenes.append(SceneInfo(
                index: out.scenes.count, startID: segments[i].id, marker: marker, number: number,
                startsAct: startsAct, actNumber: currentActNumber, actTitle: currentActTitle,
                range: i..<j, start: segments[i].t, end: end(of: j - 1, duration: duration),
                shotCount: shotInScene))
            i = j
        }
        return out
    }
}
