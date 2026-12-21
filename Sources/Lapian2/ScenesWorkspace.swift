import AppKit
import LapianCore
import SwiftUI

/// ③ 分场：把连着的镜头归成一场戏，给这场戏起名、写分析。
struct ScenesWorkspace: View {
    let app: AppState

    var body: some View {
        if app.workable.isEmpty {
            EmptyHint(title: L("还没有切出片段", "No segments yet"),
                      detail: L("先到「拆分」里切几刀，再回来分场。按 1 去拆分。", "Make some cuts in Split first, then come back to group scenes. Press 1 for Split."))
        } else {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    StageView(app: app)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    ScopedTransport(app: app, start: app.player.rangeStart, end: app.player.rangeEnd,
                                    cuts: cutsInRange)
                    ScenePanel(app: app)
                }
                .frame(width: 468)
                .background(Theme.panel)
                Rectangle().fill(Theme.line).frame(width: 1)
                SceneBoard(app: app)
            }
        }
    }

    /// 「12 个镜头」/ “12 shots”
    static func shots(_ count: Int) -> String {
        L("\(count) 个镜头", count == 1 ? "1 shot" : "\(count) shots")
    }

    private var cutsInRange: [Double] {
        let a = app.player.rangeStart, b = app.player.rangeEnd
        return app.layout.segments.map(\.start).filter { $0 > a && $0 < b }
    }
}

/// 左下：当前这一场的名字、数字和分析。
private struct ScenePanel: View {
    let app: AppState
    @FocusState private var titleFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let scene = app.layout.scene(startID: app.selectedSceneID) {
                    if scene.isReal {
                        real(scene)
                    } else {
                        loose(scene)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(app.selectedSceneID)
        }
        .onChange(of: app.focusSceneTitle) {
            Task {
                try? await Task.sleep(for: .milliseconds(60))
                titleFocused = true
                Focus.caretToEnd()
            }
        }
    }

    @ViewBuilder
    private func real(_ scene: SceneInfo) -> some View {
        if scene.startsAct, let act = scene.actNumber {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("第 \(act) 幕", "Act \(act)")).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.accent)
                TextField(L("幕名", "Act title"), text: Binding(get: { scene.actTitle },
                                              set: { app.setActTitle(scene.startID, $0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text)
                    .onSubmit { Focus.clear() }
            }
        }
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(L("第 \(scene.number ?? 0) 场", "Scene \(scene.number ?? 0)"))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.dim)
                .fixedSize()
            TextField(L("场名", "Scene title"), text: Binding(get: { scene.marker.title },
                                          set: { app.setSceneTitle(scene.startID, $0) }))
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.text)
                .focused($titleFocused)
                .onSubmit { Focus.clear() }
        }
        Text(stats(scene))
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(Theme.dim)
        TextField(L("这场戏在讲什么，是怎么拍的", "What this scene is about, how it is shot"), text: Binding(get: { scene.marker.note },
                                                    set: { app.setSceneNote(scene.startID, $0) }), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Theme.text)
            .lineLimit(4...24)
            .onSubmit { Focus.clear() }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 7))
        if let picked = pickedLine(within: scene) {
            Text(picked).font(.system(size: 11)).foregroundStyle(Theme.faint)
        }
    }

    @ViewBuilder
    private func loose(_ scene: SceneInfo) -> some View {
        Text(L("还没分场", "No scene yet"))
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Theme.dim)
        Text(pickedLine(within: nil) ?? "")
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(Theme.text)
        Text(L("用 ← → 走到这场戏的第一个镜头，按住 ⇧ 再按 → 选到最后一个，然后按 G 归成一场。",
               "Use ← → to reach the first shot of the scene, hold ⇧ and press → up to the last one, then press G to group them."))
            .font(.system(size: 12))
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func stats(_ scene: SceneInfo) -> String {
        var parts = [ScenesWorkspace.shots(scene.shotCount), Timecode.length(scene.duration)]
        if let average = scene.averageShot {
            parts.append(L("平均每个镜头 \(Timecode.length(average))", "avg \(Timecode.length(average)) per shot"))
        }
        return parts.joined(separator: "　")
    }

    /// 选中的不是整场时，说一下选了多少。
    private func pickedLine(within scene: SceneInfo?) -> String? {
        let picked = app.selection.compactMap { app.layout.info(for: $0) }
        guard !picked.isEmpty else { return nil }
        if let scene {
            let members = app.layout.segments[scene.range].filter { $0.seg.kind != .uncut }
            if picked.count == members.count { return nil }
        }
        let length = picked.reduce(0) { $0 + $1.duration }
        return L("选中 \(picked.count) 个　\(Timecode.length(length))", "\(picked.count) selected　\(Timecode.length(length))")
    }
}

/// 右边：所有镜头的小图，一场一场排。
private struct SceneBoard: View {
    let app: AppState
    private let columns = [GridItem(.adaptive(minimum: 128, maximum: 190), spacing: 8)]

    var body: some View {
        let layout = app.layout
        let left = layout.segments.filter { $0.seg.kind == .uncut }.reduce(0) { $0 + $1.duration }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ForEach(layout.scenes) { scene in
                        let members = layout.segments[scene.range].filter { $0.seg.kind != .uncut }
                        if !members.isEmpty {
                            section(scene, members)
                        }
                    }
                    if left > 0.5 {
                        Text(L("还有 \(Timecode.length(left)) 没切，不在这里显示。", "\(Timecode.length(left)) not cut yet — not shown here."))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.faint)
                    }
                }
                .padding(20)
            }
            .onChange(of: app.selectionCursor) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
            }
        }
    }

    private func section(_ scene: SceneInfo, _ members: [SegmentInfo]) -> some View {
        let current = scene.startID == app.selectedSceneID
        return VStack(alignment: .leading, spacing: 9) {
            if scene.startsAct, let act = scene.actNumber {
                HStack(spacing: 10) {
                    Text(L("第 \(act) 幕", "Act \(act)") + (scene.actTitle.isEmpty ? "" : "　\(scene.actTitle)"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Rectangle().fill(Theme.accent.opacity(0.3)).frame(height: 1)
                }
                .padding(.bottom, 4)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(scene.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(scene.isReal ? (current ? Theme.accent : Theme.text) : Theme.dim)
                Text("\(ScenesWorkspace.shots(scene.shotCount))　\(Timecode.length(scene.duration))")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Theme.faint)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { app.selectScene(scene.startID) }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(members) { info in
                    ShotCard(app: app, info: info, selected: app.selection.contains(info.id))
                        .id(info.id)
                        .onTapGesture {
                            app.clickCard(info.id, extend: NSEvent.modifierFlags.contains(.shift))
                        }
                }
            }
        }
    }
}

private struct ShotCard: View {
    let app: AppState
    let info: SegmentInfo
    let selected: Bool

    var body: some View {
        Thumb(app: app, time: info.thumbTime)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay(alignment: .bottom) {
                HStack {
                    Text(info.label).font(.system(size: 11, weight: .semibold))
                    Spacer(minLength: 4)
                    Text(info.lengthText).font(Theme.mono(10))
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 7)
                .padding(.top, 14)
                .padding(.bottom, 5)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.75)],
                                           startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 2))
            .opacity(info.seg.kind == .shot ? 1 : 0.6)
            .contentShape(Rectangle())
    }
}
