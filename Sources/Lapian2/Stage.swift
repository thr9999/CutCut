import AVFoundation
import AppKit
import LapianCore
import SwiftUI

/// 画面。没有任何控制按钮：点一下是播放 / 暂停。
final class PlayerLayerView: NSView {
    static weak var current: PlayerLayerView?
    let playerLayer = AVPlayerLayer()
    var onClick: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(playerLayer)
        PlayerLayerView.current = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer
    let onClick: () -> Void

    func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: PlayerLayerView, context: Context) {
        view.onClick = onClick
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        PlayerLayerView.current = view
    }
}

/// 画面区域：有影片就放影片，没有就说明怎么办。
struct StageView: View {
    let app: AppState

    var body: some View {
        ZStack {
            Color.black
            if app.hasVideo {
                VideoSurface(player: app.player.player) { app.player.togglePlay() }
            } else if let project = app.project {
                VStack(spacing: 10) {
                    Text(L("这台电脑上还没找到《\(project.title)》的影片", "The video of “\(project.title)” wasn't found on this Mac"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(L("把影片拖进这个窗口，或者按 ⌘O 选择。", "Drop the video into this window, or press ⌘O."))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                    Text(sourceLine(project))
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.faint)
                        .padding(.top, 4)
                    Text(L("没有影片也可以先看和改文字。", "Without the video you can still read and edit the text."))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.faint)
                }
                .multilineTextAlignment(.center)
                .padding(30)
            }
        }
        .background(Zone(kind: .stage))
    }

    private func sourceLine(_ project: Project) -> String {
        var parts = [L("要的是：\(project.video.name)", "Wanted: \(project.video.name)")]
        if let size = project.video.size {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        if let duration = project.video.duration { parts.append(Timecode.clock(duration)) }
        return parts.joined(separator: "　")
    }
}

/// 鼠标停在一把刀上时冒出来的小红钮：点它去掉这一刀。
struct KnifeRemoveButton: View {
    let app: AppState
    let knife: Knife
    var size: CGFloat = 14

    var body: some View {
        Image(systemName: "xmark")
            .font(.system(size: size * 0.5, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.warn))
            .contentShape(Rectangle())
            .onTapGesture { app.removeKnife(knife) }
            .help(L("去掉这一刀", "Remove this cut"))
            .background(Zone(kind: .mark, tag: "删刀"))
    }
}

/// 进度条。只有一条，范围由所在的界面决定：全片、全片里放大的一段、一个片段，或者一场戏。
/// 用鼠标点或拖可以直接跳到那里。放大以后，鼠标停在一把刀上，刀变红、底下冒出一个 ✕，点它去掉这一刀。
struct ScrubBar: View {
    let app: AppState
    let start: Double
    let end: Double
    var cuts: [Double] = []                    // 切点（不分朝向，画成一条竖线）
    var knives: [Knife] = []                   // 刀（分朝向：竖线两头朝它护着的那一边拐）
    var open: [Bool] = []                      // 和 knives 一一对应：这把刀没配上（它护着的那一段没闭合），画成红的
    var marks: [Double] = []                   // 镜头内标记
    var uncut: [ClosedRange<Double>] = []      // 还没切的部分
    var fill = true                            // 放过的部分要不要填色
    var ruler = false                          // 底下要不要画一排时间刻度
    var zoomed = false                         // 显示的只是全片里放大的一段：鼠标按着的时候这一段先不跟着挪
    var headColor = Color.white                // 播放头的颜色
    var tag: String?

    /// 那条线离顶上多远。有没有刻度都一样，刻度画在它下面多出来的地方。
    private static let mid: CGFloat = 14

    /// 刻度隔多久一格：大格标时间，小格只画一道。一屏最多十个大格。
    static func rulerSteps(_ span: Double) -> (major: Double, minor: Double) {
        let table: [(Double, Double)] = [
            (1, 0), (2, 1), (5, 1), (10, 5), (30, 10), (60, 30), (120, 60), (300, 60),
            (600, 300), (900, 300), (1800, 600), (3600, 1800), (7200, 3600),
        ]
        return table.first { span / $0.0 <= 10 } ?? (14400, 3600)
    }

    /// 一把刀画在离左边多远。
    /// 每把刀往自己护着的那一边让开一点：背靠背的两刀（硬切）中间留一道缝，看得出是 ][。
    /// 只框住一帧的那两把反过来，各往外让：画出来是一个小框 []，不会和硬切看混。
    private func knifePlaces(width: CGFloat) -> [CGFloat] {
        let span = max(end - start, 0.001)
        let apart: CGFloat = !zoomed ? 1 : (span <= 200 ? 2 : 1.5)
        let frame = app.player.frameDuration * 1.5
        var out = knives.map { CGFloat(($0.t - start) / span) * width + ($0.facing == .right ? apart : -apart) }
        // 刀是按时间排好的：[ 后面紧跟着不到一帧半的 ]，就是框住一帧的那一对
        for i in knives.indices.dropLast()
        where knives[i].facing == .right && knives[i + 1].facing == .left && knives[i + 1].t - knives[i].t < frame {
            out[i] -= apart * 2
            out[i + 1] += apart * 2
        }
        return out
    }

    /// 鼠标现在停在第几把刀上（只在放大以后、片子停着的时候算；片头片尾那两刀不算）。
    private func hotKnife(_ places: [CGFloat]) -> Int? {
        guard zoomed, ruler, app.hasVideo, !app.player.isPlaying, let pointer = app.barPointer else { return nil }
        var best: Int?
        var nearest: CGFloat = 8
        for (i, knife) in knives.enumerated() where !knife.fixed && knife.t > start - 0.0005 && knife.t < end + 0.0005 {
            let distance = abs(places[i] - pointer)
            if distance < nearest {
                best = i
                nearest = distance
            }
        }
        return best
    }

    var body: some View {
        let time = app.player.time
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let places = knifePlaces(width: width)
            let hot = hotKnife(places)
            ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                let span = max(end - start, 0.001)
                func x(_ t: Double) -> CGFloat { CGFloat((t - start) / span) * size.width }
                let mid = ScrubBar.mid
                let track = CGRect(x: 0, y: mid - 2, width: size.width, height: 4)
                ctx.fill(Path(roundedRect: track, cornerRadius: 2), with: .color(.white.opacity(0.26)))

                // 还没切的部分暗一些：一眼看出切到哪了
                for range in uncut {
                    let a = max(range.lowerBound, start), b = min(range.upperBound, end)
                    guard b > a else { continue }
                    ctx.fill(Path(CGRect(x: x(a), y: mid - 2, width: x(b) - x(a), height: 4)),
                             with: .color(Theme.bg.opacity(0.6)))
                }

                if ruler {
                    // 时间刻度：画在线的下面，淡淡的，不和刀抢
                    let steps = ScrubBar.rulerSteps(span)
                    let margin = 0.0
                    func each(_ step: Double, _ draw: (Double) -> Void) {
                        let first = Int(((start - margin) / step).rounded(.up))
                        let last = Int(((end + margin) / step).rounded(.down))
                        guard first <= last else { return }
                        for i in first...last where i > 0 { draw(Double(i) * step) }
                    }
                    if steps.minor > 0 {
                        each(steps.minor) { t in
                            ctx.fill(Path(CGRect(x: x(t) - 0.5, y: mid + 4, width: 1, height: 2)),
                                     with: .color(.white.opacity(0.2)))
                        }
                    }
                    each(steps.major) { t in
                        guard t < app.duration else { return }
                        let at = x(t)
                        ctx.fill(Path(CGRect(x: at - 0.5, y: mid + 4, width: 1, height: 5)),
                                 with: .color(.white.opacity(0.34)))
                        // 贴着边、会被切掉半截的时间不标
                        let label = Timecode.clock(t)
                        let half = CGFloat(label.count) * 2.8 + 2
                        guard at >= half, at <= size.width - half else { return }
                        ctx.draw(Text(label).font(Theme.mono(9)).foregroundStyle(Theme.faint),
                                 at: CGPoint(x: at, y: mid + 15), anchor: .center)
                    }
                }

                let head = x(min(max(time, start), end))
                if fill {
                    ctx.fill(Path(roundedRect: CGRect(x: 0, y: mid - 2, width: head, height: 4), cornerRadius: 2),
                             with: .color(Theme.accent.opacity(0.9)))
                }
                for cut in cuts where cut > start + 0.0005 && cut < end - 0.0005 {
                    ctx.fill(Path(CGRect(x: x(cut) - 0.5, y: mid - 6, width: 1, height: 12)),
                             with: .color(.white.opacity(0.5)))
                }
                // 刀：看得越短，刀离得越开，就画得越大越亮
                let blade: (tall: CGFloat, hook: CGFloat, line: CGFloat, light: Double, apart: CGFloat) =
                    !zoomed ? (6, 3, 1, 0.6, 1) : (span <= 200 ? (9, 4, 1.6, 0.95, 2) : (8, 3, 1.3, 0.85, 1.5))
                let edge = zoomed ? -0.0005 : 0.0005              // 放大以后，落在这一段两头上的刀也要画
                for (i, knife) in knives.enumerated() where knife.t > start + edge && knife.t < end - edge {
                    let side: CGFloat = knife.facing == .right ? 1 : -1
                    let at = places[i]
                    let hook = side * blade.hook
                    var path = Path()
                    path.move(to: CGPoint(x: at + hook, y: mid - blade.tall))
                    path.addLine(to: CGPoint(x: at, y: mid - blade.tall))
                    path.addLine(to: CGPoint(x: at, y: mid + blade.tall))
                    path.addLine(to: CGPoint(x: at + hook, y: mid + blade.tall))
                    if i == hot {
                        ctx.stroke(path, with: .color(Theme.warn), lineWidth: blade.line + 0.8)
                    } else if open.indices.contains(i), open[i] {
                        ctx.stroke(path, with: .color(Theme.warn), lineWidth: blade.line)
                    } else {
                        ctx.stroke(path, with: .color(.white.opacity(blade.light)), lineWidth: blade.line)
                    }
                }
                for mark in marks where mark >= start && mark <= end {
                    ctx.fill(Path(ellipseIn: CGRect(x: x(mark) - 3, y: mid - 12, width: 6, height: 6)),
                             with: .color(Theme.accent))
                }
                let reach: CGFloat = ruler ? 13 : 10              // 有刻度的那种，播放头比刀高出一截
                ctx.fill(Path(roundedRect: CGRect(x: head - 1, y: mid - reach, width: 2, height: reach * 2), cornerRadius: 1),
                         with: .color(headColor))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard app.hasVideo else { return }
                if zoomed { app.holdBar() }
                let fraction = Double(min(max(value.location.x / width, 0), 1))
                let target = start + fraction * (end - start)
                app.player.seek(to: min(target, max(start, end - app.player.frameDuration)))
            }.onEnded { _ in
                app.releaseBar()
            })
            if let hot {
                KnifeRemoveButton(app: app, knife: knives[hot], size: 14)
                    .position(x: places[hot], y: ScrubBar.mid + 13)
            }
            }
            .onContinuousHover { phase in
                guard zoomed, ruler else { return }
                switch phase {
                case .active(let point): app.barPointer = point.x
                case .ended: app.barPointer = nil
                }
            }
        }
        .frame(height: ruler ? 34 : 28)
        .background(Zone(kind: .stage, tag: tag))
    }
}

/// 进度条放大以后，它底下那条细线：这是整部片子，亮的一块是上面的进度条现在显示的那一段。
/// 点或拖这条线，可以直接跳到片子的别处。
struct FilmMap: View {
    let app: AppState
    let window: ClosedRange<Double>
    var uncut: [ClosedRange<Double>] = []

    var body: some View {
        let total = max(app.duration, 0.001)
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            Canvas { ctx, size in
                func x(_ t: Double) -> CGFloat { CGFloat(t / total) * size.width }
                let mid = size.height / 2
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: mid - 1, width: size.width, height: 2), cornerRadius: 1),
                         with: .color(.white.opacity(0.26)))
                for range in uncut where range.upperBound > range.lowerBound {
                    ctx.fill(Path(CGRect(x: x(range.lowerBound), y: mid - 1,
                                         width: x(range.upperBound) - x(range.lowerBound), height: 2)),
                             with: .color(Theme.bg.opacity(0.6)))
                }
                // 现在看的这一段。再短也留 4 个点宽，不然看不见
                var a = x(window.lowerBound), b = x(window.upperBound)
                if b - a < 4 {
                    let center = min(max((a + b) / 2, 2), size.width - 2)
                    a = center - 2
                    b = center + 2
                }
                ctx.fill(Path(roundedRect: CGRect(x: a, y: mid - 4, width: b - a, height: 8), cornerRadius: 2),
                         with: .color(.white.opacity(0.88)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard app.hasVideo else { return }
                let fraction = Double(min(max(value.location.x / width, 0), 1))
                app.player.seek(to: min(fraction * total, max(0, total - app.player.frameDuration)))
            })
        }
        .frame(height: 12)
        .background(Zone(kind: .stage, tag: "全片位置条"))
    }
}

/// 标记和分场里用的进度条：只管当前这一段。
struct ScopedTransport: View {
    let app: AppState
    let start: Double
    let end: Double
    var cuts: [Double] = []
    var marks: [Double] = []

    var body: some View {
        let time = app.player.time
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(Timecode.inner(min(max(time, start), end) - start))
                    .font(Theme.mono(13, .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(app.player.loop ? L("循环", "Loop") : L("放一遍", "Once"))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.faint)
                Text(Timecode.length(end - start))
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.dim)
            }
            ScrubBar(app: app, start: start, end: end, cuts: cuts, marks: marks)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .opacity(app.hasVideo ? 1 : 0.3)
    }
}

/// 没东西可看时，中间的一句话。
struct EmptyHint: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.dim)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
