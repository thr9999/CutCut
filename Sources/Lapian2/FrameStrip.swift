import AppKit
import LapianCore
import SwiftUI

/// 按住 V（或者刀举着）时，盖在进度条上的一排画面：当前帧在正中间，左右是它前后的帧。
/// 这一排是用来找下刀的地方的，所以帧一张挨一张排满整行，越多越好；点哪一帧就跳到哪一帧。
/// 只有有刀的地方才留出一条缝、画上刀：「[」朝右，贴着它后面那一帧；「]」朝左，贴着它前面那一帧。
/// 落下的刀是白的，举着还没落的刀是暖黄的；片头片尾那两刀固定不动，画得淡一些。
/// 没配上的刀（它护着的那一段没闭合）是红的，轻轻地闪，提醒这里还差一刀。
/// 鼠标停在一把落下的刀上，刀变红、中间冒出一个 ✕，点它去掉这一刀。
struct FrameStrip: View {
    let app: AppState
    @State private var hovered: Double?

    private static let top: CGFloat = 38           // 画面那一排离顶上多远
    private static let bottom: CGFloat = 18        // 画面那一排离底下多远
    /// 一帧画多宽，从小到大几档。帧越小，一行排得越多。按住 V 时按 − ＝ 换档。
    static let widths: [CGFloat] = [46, 60, 76, 96]
    static let defaultWidth: CGFloat = 60

    /// 这一排一共多高：跟着帧的高度走。
    static func height(_ app: AppState) -> CGFloat {
        top + frameSize(aspect: app.frameAspect, width: app.stripWidth).height + bottom
    }
    private static let gap: CGFloat = 2            // 没有刀的两帧之间
    private static let oneKnife: CGFloat = 18      // 有一把刀的缝
    private static let twoKnives: CGFloat = 28     // 两把刀背靠背的缝

    /// 现在这一排里画了哪些帧、各在什么位置（自检用）。
    @MainActor static var shown: [(offset: Int, start: Double, rect: CGRect)] = []

    var body: some View {
        GeometryReader { geo in
            content(width: geo.size.width)
        }
        .frame(height: FrameStrip.height(app))
        .background(Theme.bg)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .clipped()
        .background(Zone(kind: .stage))
    }

    private struct Slot: Identifiable {
        let offset: Int          // 离当前帧几帧
        let start: Double        // 这一帧从什么时候开始
        let x: CGFloat
        let reachable: Bool      // 现在走得到（标记界面里只能在这一段里面走）
        var id: String { String(format: "帧%.4f", start) }
    }

    private enum BladeStyle { case dropped, fixed, raised }

    private struct Blade: Identifiable {
        let facing: Facing
        let x: CGFloat           // 竖线的位置
        let style: BladeStyle
        let time: Double         // 落在哪条缝上
        let open: Bool           // 没配上：它护着的那一段没闭合
        let hitX: CGFloat        // 鼠标的感应区从哪开始、多宽
        let hitWidth: CGFloat
        var id: String { String(format: "刀%@%.4f", facing.rawValue, time) }
        var knife: Knife { Knife(t: time, facing: facing) }

        func isHot(_ hovered: Knife?) -> Bool {
            guard style == .dropped, let hovered else { return false }
            return hovered.facing == facing && abs(hovered.t - time) < 0.0005
        }
    }

    private struct Arrangement {
        var size = CGSize.zero
        var slots: [Slot] = []
        var blades: [Blade] = []
        var here: Double?        // 当前帧从什么时候开始
        var next: Double?        // 它后面那条缝的时间
        var raised: Facing?
    }

    /// 一帧画多大：宽度按选的那一档，高度跟着片子的比例走（太高、太扁的片子收一收）。
    static func frameSize(aspect: CGFloat, width wanted: CGFloat) -> CGSize {
        var width = wanted
        var height = (width / aspect).rounded()
        if height > 76 {
            height = 76
            width = (height * aspect).rounded()
        } else if height < 30 {
            height = 30
            width = (height * aspect).rounded()
        }
        return CGSize(width: width, height: height)
    }

    private func arrange(width: CGFloat) -> Arrangement {
        let player = app.player
        var out = Arrangement()
        let size = FrameStrip.frameSize(aspect: app.frameAspect, width: app.stripWidth)
        out.size = size
        // 左右各排到出了边为止（多取一帧，为了知道最外面那条缝落在什么时间）
        let radius = Int((width / 2 / (size.width + FrameStrip.gap)).rounded(.up)) + 1
        let starts = player.frameStarts(around: player.time, radius: radius)
        let center = radius
        let total = app.duration
        let tolerance = player.frameDuration * 0.5
        let project = app.project
        let raised = app.knife?.shown == true ? app.knifeFacing : nil
        out.raised = raised

        /// 第 i 格左边那条缝落在什么时间。
        func seamTime(_ i: Int) -> Double? {
            if i < starts.count, let start = starts[i] { return start }
            return i > 0 && starts[i - 1] != nil ? total : nil     // 前一帧是最后一帧：这条缝就是片尾
        }
        /// 第 i 格左边那条缝上的刀：朝左的 ] 和朝右的 [。
        func knives(_ i: Int) -> (left: BladeStyle?, right: BladeStyle?) {
            var left: BladeStyle?, right: BladeStyle?
            if let time = seamTime(i), let project {
                for knife in project.knives(at: time, duration: total, tolerance: tolerance) {
                    let style: BladeStyle = knife.fixed ? .fixed : .dropped
                    if knife.facing == .left { left = style } else { right = style }
                }
            }
            // 举着的刀：朝右的在当前帧前面，朝左的在当前帧后面
            if raised == .right, i == center { right = .raised }
            if raised == .left, i == center + 1 { left = .raised }
            return (left, right)
        }
        func seamWidth(_ k: (left: BladeStyle?, right: BladeStyle?)) -> CGFloat {
            switch (k.left != nil, k.right != nil) {
            case (true, true): return FrameStrip.twoKnives
            case (false, false): return FrameStrip.gap
            default: return FrameStrip.oneKnife
            }
        }

        // 当前帧在正中间，往两边一格一格排
        var xs = [CGFloat](repeating: 0, count: starts.count)
        xs[center] = ((width - size.width) / 2).rounded()
        var seams: [(left: BladeStyle?, right: BladeStyle?)] = (0...starts.count).map { knives($0) }
        if starts.count > center + 1 {
            for i in (center + 1)..<starts.count { xs[i] = xs[i - 1] + size.width + seamWidth(seams[i]) }
        }
        for i in stride(from: center - 1, through: 0, by: -1) { xs[i] = xs[i + 1] - seamWidth(seams[i + 1]) - size.width }
        // 最左边那一格的左边、最右边那一格的右边都在屏幕外面，不画
        seams[0] = (nil, nil)
        seams[starts.count] = (nil, nil)

        for i in starts.indices {
            if let start = starts[i], xs[i] + size.width > 0, xs[i] < width {
                let reachable = start >= player.rangeStart - tolerance && start < player.rangeEnd - tolerance
                out.slots.append(Slot(offset: i - center, start: start, x: xs[i], reachable: reachable))
            }
            guard i > 0 else { continue }
            let seam = seams[i]
            let time = seamTime(i) ?? 0
            // 一条缝上只有一把刀：感应区占满这条缝；两把背靠背：一人一半
            let double = seam.left != nil && seam.right != nil
            func lone(_ facing: Facing, _ style: BladeStyle) -> Bool {
                style != .raised
                    && project?.isUnpaired(Knife(t: time, facing: facing), duration: total, tolerance: tolerance) == true
            }
            if let style = seam.left {
                let x = xs[i - 1] + size.width + 10
                out.blades.append(Blade(facing: .left, x: x, style: style, time: time, open: lone(.left, style),
                                        hitX: x - 8, hitWidth: double ? 12 : 16))
            }
            if let style = seam.right {
                let x = xs[i] - 10
                out.blades.append(Blade(facing: .right, x: x, style: style, time: time, open: lone(.right, style),
                                        hitX: double ? x - 4 : x - 8, hitWidth: double ? 12 : 16))
            }
        }
        out.here = starts[center]
        out.next = seamTime(center + 1)
        return out
    }

    private func content(width: CGFloat) -> some View {
        let all = arrange(width: width)
        let size = all.size
        let y = FrameStrip.top
        let height = FrameStrip.height(app)
        let hovered = app.hoverKnife
        FrameStrip.shown = all.slots.map {
            ($0.offset, $0.start, CGRect(x: $0.x, y: y, width: size.width, height: size.height))
        }

        return ZStack(alignment: .topLeading) {
            header(raised: all.raised, here: all.here, next: all.next)
                .frame(width: width - 40, height: 18)
                .offset(x: 20, y: 9)

            ForEach(all.slots) { slot in
                cell(slot, size: size)
                    .offset(x: slot.x, y: y)
                    .zIndex(slot.offset == 0 ? 1 : 0)
            }

            // 有没配上的刀时才一直重画（让它闪）；没有就不费这个劲
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !all.blades.contains { $0.open })) { timeline in
                // 一秒多一个来回，最暗也看得见
                let beat = 0.5 + 0.5 * sin(timeline.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.2)
                let pulse = 0.3 + 0.7 * beat
                Canvas { ctx, _ in
                    for blade in all.blades {
                        let raised = blade.style == .raised
                        let path = FrameStrip.blade(blade.facing, x: blade.x, top: y, height: size.height,
                                                    reach: raised ? 11 : 9)
                        switch blade.style {
                        case .raised:
                            var glow = ctx
                            glow.addFilter(.shadow(color: Theme.accent.opacity(0.9), radius: 6))
                            glow.stroke(path, with: .color(Theme.accent),
                                        style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                        case .dropped, .fixed:
                            let color: Color = blade.isHot(hovered) ? Theme.warn
                                : blade.open ? Theme.warn.opacity(pulse)
                                : .white.opacity(blade.style == .fixed ? 0.45 : 1)
                            ctx.stroke(path, with: .color(color),
                                       style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
                .frame(width: width, height: height)
            }
            .frame(width: width, height: height)
            .allowsHitTesting(false)

            // 落下的刀：鼠标停上去，中间冒出一个 ✕，点它去掉这一刀
            ForEach(all.blades.filter { $0.style == .dropped }) { blade in
                Color.clear
                    .frame(width: blade.hitWidth, height: size.height + 18)
                    .contentShape(Rectangle())
                    .overlay {
                        if blade.isHot(hovered) {
                            KnifeRemoveButton(app: app, knife: blade.knife, size: blade.hitWidth)
                        }
                    }
                    .onHover { inside in
                        if inside {
                            app.hoverKnife = blade.knife
                        } else if blade.isHot(app.hoverKnife) {
                            app.hoverKnife = nil
                        }
                    }
                    .offset(x: blade.hitX, y: y - 9)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .onDisappear { app.hoverKnife = nil }
    }

    /// 一把刀的样子：一条竖线，上下两头朝它护着的那一边拐。
    private static func blade(_ facing: Facing, x: CGFloat, top: CGFloat, height: CGFloat, reach: CGFloat) -> Path {
        let hook: CGFloat = facing == .right ? 6 : -6
        let y0 = top - reach, y1 = top + height + reach
        var path = Path()
        path.move(to: CGPoint(x: x + hook, y: y0))
        path.addLine(to: CGPoint(x: x, y: y0))
        path.addLine(to: CGPoint(x: x, y: y1))
        path.addLine(to: CGPoint(x: x + hook, y: y1))
        return path
    }

    private func cell(_ slot: Slot, size: CGSize) -> some View {
        let current = slot.offset == 0
        let hot = hovered == slot.start && !current && slot.reachable
        return FrameThumb(app: app, start: slot.start)
            .frame(width: size.width, height: size.height)
            .opacity(current || hot ? 1 : (slot.reachable ? 0.8 : 0.28))
            .overlay {
                // 当前帧的白框画在外面一圈，不挡画面
                if current {
                    Rectangle().strokeBorder(Color.white, lineWidth: 2).padding(-2)
                } else if hot {
                    Rectangle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside {
                    hovered = slot.start
                } else if hovered == slot.start {
                    hovered = nil
                }
            }
            .onTapGesture { app.jumpToFrame(slot.start) }
    }

    /// 顶上一行：左边说这一帧（或者这把刀）是怎么回事，右边是这时候能做的事。
    private func header(raised: Facing?, here: Double?, next: Double?) -> some View {
        HStack(spacing: 14) {
            if let raised {
                Text(raised == .left
                     ? L("]　刀朝左，落在这一帧后面：这一帧是前面那一段的最后一帧", "]　after this frame — it is the last frame of what comes before")
                     : L("[　刀朝右，落在这一帧前面：这一帧是后面那一段的第一帧", "[　before this frame — it is the first frame of what comes after"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accent)
                Spacer(minLength: 8)
                HintView(hint: Hint(keys: ["← →"], text: "] [", tip: L("← →：选这一刀朝左 ] 还是朝右 [", "← →: choose ] or [")))
                HintView(hint: Hint(keys: ["C"], press: .release, icons: [Glyph.cut], tip: L("松开 C：落刀", "Release C: cut")))
                HintView(hint: Hint(keys: ["Esc"], icons: [Glyph.cancel], tip: L("Esc：收刀，不切", "Esc: cancel, no cut")))
            } else {
                if let here {
                    Text(Timecode.frames(here, fps: app.player.fps))
                        .font(Theme.mono(11, .medium))
                        .foregroundStyle(Theme.text)
                }
                Text(place(here: here, next: next))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                Spacer(minLength: 8)
                HintView(hint: Hint(lead: Glyph.swipe, keys: ["← →"], text: L("1 帧", "1f"),
                                    tip: L("← → 或者双指滑：走一帧", "← → or two-finger swipe: step one frame")))
                HintView(hint: Hint(icons: [Glyph.click], tip: L("鼠标点哪一帧，就跳到哪一帧", "Click a frame to jump to it")))
                HintView(hint: Hint(keys: ["− ="], icons: [Glyph.size],
                                    tip: L("帧小一些（排得更多）/ 大一些", "Smaller frames (more of them) / larger")))
                HintView(hint: Hint(keys: ["C"], icons: [Glyph.cut], tip: L("落刀", "Cut")))
            }
        }
        .lineLimit(1)
    }

    /// 「镜头 3　第一帧」这样的一句：当前帧在哪一段、是不是它的头一帧或者最后一帧。
    private func place(here: Double?, next: Double?) -> String {
        guard let here, let project = app.project else { return "" }
        let tolerance = app.player.frameDuration * 0.5
        let index = project.index(at: here + tolerance)
        guard app.layout.segments.indices.contains(index) else { return "" }
        let info = app.layout.segments[index]
        let first = abs(here - info.start) < tolerance
        let last = next.map { abs($0 - info.end) < tolerance } ?? false
        var text = info.label
        if info.single {
            // 独立帧：名字已经说了它只有这一帧
        } else if first && last {
            text += L("　只有这一帧", "　single frame")
        } else if first {
            text += L("　第一帧", "　first frame")
        } else if last {
            text += L("　最后一帧", "　last frame")
        }
        return text
    }
}

/// 片子里从 start 开始的那一帧，一帧不差。片子自带的黑边不画。
struct FrameThumb: View {
    let app: AppState
    let start: Double
    @State private var image: NSImage?
    @State private var imageCrop: CGRect?

    private struct Wanted: Equatable {
        let start: Double
        let crop: CGRect
    }

    var body: some View {
        let crop = app.frameCrop
        let shown = (imageCrop == crop ? image : nil) ?? app.thumbs.cachedFrame(start)
        Color.white.opacity(0.05)
            .overlay {
                if let shown {
                    Image(nsImage: shown).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: Wanted(start: start, crop: crop)) {
                if let loaded = await app.thumbs.loadFrame(start) {
                    image = loaded
                    imageCrop = crop
                }
            }
    }
}
