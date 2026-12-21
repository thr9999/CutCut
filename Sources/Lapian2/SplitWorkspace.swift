import LapianCore
import SwiftUI

/// ① 拆分：在全片上一刀一刀切。刀有朝向：「[」朝右开始一段，「]」朝左收住一段，闭合的 [ … ] 就是一个镜头。
/// 按住 V（或者按住 C 把刀举着）时，进度条那里换成当前帧和前后几帧。
struct SplitWorkspace: View {
    let app: AppState
    /// 底下那一块（时间、进度条、全片位置）一共多高。
    static let transportHeight: CGFloat = 83

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                StageView(app: app)
                SplitTransport(app: app)
            }
            .overlay(alignment: .bottom) {
                if app.stripShown { FrameStrip(app: app) }
            }
            Rectangle().fill(Theme.line).frame(width: 1)
            SegmentList(app: app).frame(width: 236)
        }
    }
}

/// 拆分的进度条。右上角有两档：全片、3 分钟。
/// 放大以后，进度条只显示当前位置前后的那一段，底下多一条细线告诉你这一段在全片的哪里。
private struct SplitTransport: View {
    let app: AppState

    var body: some View {
        let time = app.player.time
        let window = app.barWindow
        let zoomed = app.barZoom > 0
        let segments = app.layout.segments
        let uncut = segments.filter { $0.seg.kind == .uncut }.map { $0.start...max($0.start, $0.end) }
        // 片头片尾那两刀不画；没配上的刀画成红的
        let allKnives = app.project?.knives(duration: app.duration) ?? []
        let lone = app.project?.unpaired(duration: app.duration) ?? []
        let shown = allKnives.indices.filter { !allKnives[$0].fixed }
        VStack(spacing: 0) {
            ZStack {
                HStack(alignment: .center) {
                    Text(Timecode.frames(time, fps: app.player.fps))
                        .font(Theme.mono(15, .medium))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    ZoomSwitch(app: app)
                }
                if let info = app.currentInfo {
                    Text(info.single ? "\(info.label)　\(info.lengthText)"
                         : "\(info.label)　\(Timecode.length(max(0, time - info.start))) / \(Timecode.length(info.duration))")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                        .monospacedDigit()
                }
            }
            .frame(height: 20)
            ScrubBar(app: app, start: window.lowerBound, end: window.upperBound,
                     knives: shown.map { allKnives[$0] }, open: shown.map { lone[$0] },
                     uncut: uncut, fill: false, ruler: true, zoomed: zoomed,
                     headColor: Theme.accent, tag: "拆分进度条")              // 播放头是暖黄的，和白色的刀分开
                .padding(.top, 3)
            // 最底下一行：两头是片头和片尾的时间；放大以后中间是全片，亮的一块是上面显示的那一段
            HStack(spacing: 8) {
                Text(Timecode.clock(0))
                if zoomed {
                    FilmMap(app: app, window: window, uncut: uncut)
                } else {
                    Spacer(minLength: 0)
                }
                Text(Timecode.clock(app.duration))
            }
            .font(Theme.mono(10))
            .foregroundStyle(Theme.faint)
            .frame(height: 12)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .opacity(app.hasVideo ? 1 : 0.3)
    }
}

/// 进度条看多长的一段：两档，点一下就换。片子比某一档还短，那一档就点不了。
private struct ZoomSwitch: View {
    let app: AppState

    var body: some View {
        HStack(spacing: 1) {
            ForEach(AppState.zoomLevels, id: \.self) { level in
                let on = app.barZoom == level
                let usable = app.zoomAvailable(level)
                Text(AppState.zoomName(level))
                    .font(.system(size: 11, weight: on ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(on ? Theme.text : (usable ? Theme.dim : Theme.faint.opacity(0.55)))
                    .padding(.horizontal, 10)
                    .frame(height: 18)
                    .background(on ? Color.white.opacity(0.15) : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { app.setZoom(level) }
                    .background(Zone(kind: .mark, tag: "档位 \(Int(level))"))
            }
        }
        .padding(1)
        .background(Color.white.opacity(0.055), in: Capsule())
        .fixedSize()
        .help(L("进度条看多长的一段。按 − ＝ 或者双指捏合也能换", "How much of the film the timeline shows. − = or pinch also changes it"))
    }
}

/// 右边的片段列表：闭合了几个镜头、还有几段没闭合。点一下跳过去。
private struct SegmentList: View {
    let app: AppState

    var body: some View {
        let segments = app.layout.segments
        let closed = segments.filter { $0.seg.state == .closed }.count
        let open = segments.filter { $0.seg.state == .open }.count
        VStack(alignment: .leading, spacing: 0) {
            Text(open > 0 ? L("闭合 \(closed) 段　还有 \(open) 段没闭合", "\(closed) closed　\(open) open")
                          : L("闭合 \(closed) 段", "\(closed) closed"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.dim)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(segments) { info in
                            SegmentRow(app: app, info: info, current: info.id == app.currentID)
                                .id(info.id)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .onChange(of: app.currentID) { _, id in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
                }
                .onAppear { proxy.scrollTo(app.currentID, anchor: .center) }
            }
        }
        .background(Theme.panel)
    }
}

private struct SegmentRow: View {
    let app: AppState
    let info: SegmentInfo
    let current: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if info.seg.kind == .uncut {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(Theme.faint, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                } else {
                    Thumb(app: app, time: info.thumbTime)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            .frame(width: 64, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                // 两边的刀：有就亮着，没有就暗着。两边都亮才是闭合的
                HStack(spacing: 4) {
                    Text("[").foregroundStyle(info.seg.head ? Theme.text : Theme.faint.opacity(0.5))
                    Text(info.label)
                        .font(.system(size: 12, weight: current ? .semibold : .regular))
                        .foregroundStyle(info.seg.state == .closed ? Theme.text : Theme.dim)
                    Text("]").foregroundStyle(info.seg.tail ? Theme.text : Theme.faint.opacity(0.5))
                }
                .font(Theme.mono(12, .medium))
                Text("\(Timecode.clock(info.start))　\(info.lengthText)")
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.faint)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(current ? Color.white.opacity(0.08) : Color.clear)
        .overlay(alignment: .leading) {
            if current { Rectangle().fill(Theme.accent).frame(width: 2) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            app.player.pause()
            app.player.seek(to: info.start)
        }
    }
}
