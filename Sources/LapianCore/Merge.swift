import Foundation

/// 两台电脑各改了同一个工程时，把两边的改动合到一起。
/// 以片段为单位、栏目为粒度：各改各的都保留；真改到同一处，留较晚的那次，并写一条说明。
public struct MergeOutcome: Sendable {
    public var project: Project
    public var notes: [String]
}

public enum ProjectMerge {
    /// base 是两边分开之前的共同版本；没有（两台电脑各自新建的）就传 nil。
    public static func merge(base: Project?, ours: Project, theirs: Project) -> MergeOutcome {
        var notes: [String] = []
        let preferOurs = ours.modifiedAt >= theirs.modifiedAt
        let later = preferOurs ? ours : theirs
        var out = later

        out.format = max(ours.format, theirs.format)
        out.title = pick(base: base?.title, ours: ours.title, theirs: theirs.title, preferOurs: preferOurs)
        out.video = mergeVideo(base: base?.video, ours: ours.video, theirs: theirs.video,
                               preferOurs: preferOurs, notes: &notes)

        out.segments = mergeList(
            base: base?.segments ?? [], ours: ours.segments, theirs: theirs.segments,
            both: { b, o, t in
                var conflict = false
                let merged = mergeSegment(base: b, ours: o, theirs: t, preferOurs: preferOurs, conflict: &conflict)
                if conflict {
                    notes.append(L("\(Timecode.clock(merged.t)) 开始的片段两台电脑都改了同一栏，保留了较晚的修改。",
                                   "The segment at \(Timecode.clock(merged.t)) had the same field edited on both Macs; the later edit was kept."))
                }
                return merged
            },
            deletedVsChanged: { seg in
                notes.append(L("\(Timecode.clock(seg.t)) 开始的片段在一台电脑上被合并掉、在另一台上被改过，保留了下来。",
                               "The segment at \(Timecode.clock(seg.t)) was merged away on one Mac and edited on the other; it was kept."))
            })

        out.marks = mergeList(
            base: base?.marks ?? [], ours: ours.marks, theirs: theirs.marks,
            both: { _, o, t in preferOurs ? o : t },
            deletedVsChanged: { _ in })

        out.modifiedAt = max(ours.modifiedAt, theirs.modifiedAt)
        out.modifiedBy = later.modifiedBy
        out.normalize()
        return MergeOutcome(project: out, notes: notes)
    }

    private static func pick<V: Equatable>(base: V?, ours: V, theirs: V, preferOurs: Bool) -> V {
        if ours == theirs { return ours }
        if let base {
            if ours == base { return theirs }
            if theirs == base { return ours }
        }
        return preferOurs ? ours : theirs
    }

    private static func mergeList<T: Identifiable & Equatable>(
        base: [T], ours: [T], theirs: [T],
        both: (T?, T, T) -> T,
        deletedVsChanged: (T) -> Void
    ) -> [T] where T.ID == String {
        let b = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let o = Dictionary(ours.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let t = Dictionary(theirs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [T] = []
        var seen = Set<String>()
        for id in ours.map(\.id) + theirs.map(\.id) where seen.insert(id).inserted {
            switch (b[id], o[id], t[id]) {
            case let (bv, ov?, tv?):
                result.append(ov == tv ? ov : both(bv, ov, tv))
            case let (bv?, ov?, nil):
                // 对方删掉了：我们没动就跟着删，我们改过就留下
                if ov != bv {
                    result.append(ov)
                    deletedVsChanged(ov)
                }
            case let (bv?, nil, tv?):
                if tv != bv {
                    result.append(tv)
                    deletedVsChanged(tv)
                }
            case let (nil, ov?, nil):
                result.append(ov)
            case let (nil, nil, tv?):
                result.append(tv)
            default:
                break
            }
        }
        return result
    }

    private static func mergeSegment(base: Segment?, ours: Segment, theirs: Segment,
                                     preferOurs: Bool, conflict: inout Bool) -> Segment {
        var out = ours

        func take<V: Equatable>(_ path: WritableKeyPath<Segment, V>) {
            let o = ours[keyPath: path], t = theirs[keyPath: path]
            if o == t { return }
            if let base {
                let b = base[keyPath: path]
                if o == b { out[keyPath: path] = t; return }
                if t == b { return }
            }
            conflict = true
            out[keyPath: path] = preferOurs ? o : t
        }

        func takeText(_ path: WritableKeyPath<Segment, String>) {
            let o = ours[keyPath: path], t = theirs[keyPath: path]
            if o == t { return }
            if let base {
                let b = base[keyPath: path]
                if o == b { out[keyPath: path] = t; return }
                if t == b { return }
            } else {
                // 没有共同版本：一边空着、一边写了，用写了的
                if o.isEmpty { out[keyPath: path] = t; return }
                if t.isEmpty { return }
            }
            conflict = true
            out[keyPath: path] = preferOurs ? o : t
        }

        take(\.t)
        take(\.kind)
        take(\.head)
        take(\.tail)
        for field in Segment.textFields { takeText(field) }
        take(\.scene)
        take(\.act)
        return out
    }

    private static func mergeVideo(base: VideoRef?, ours: VideoRef, theirs: VideoRef,
                                   preferOurs: Bool, notes: inout [String]) -> VideoRef {
        if ours == theirs { return ours }
        if let base {
            if ours == base { return theirs }
            if theirs == base { return ours }
        }
        switch (ours.fingerprint, theirs.fingerprint) {
        case (nil, .some):
            return theirs
        case (.some, nil):
            return ours
        case let (a?, b?) where a != b:
            notes.append(L("两台电脑给这个工程绑定了不同的片源，保留了较晚绑定的那一个。请确认两台电脑用的是同一个影片文件。",
                           "The two Macs bound different video files to this project; the later one was kept. Make sure both Macs use the same video file."))
            return preferOurs ? ours : theirs
        default:
            var out = preferOurs ? ours : theirs
            let other = preferOurs ? theirs : ours
            if out.fullHash == nil { out.fullHash = other.fullHash }
            if out.size == nil { out.size = other.size }
            if out.duration == nil { out.duration = other.duration }
            if out.frame == nil { out.frame = other.frame }
            return out
        }
    }
}
