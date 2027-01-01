import AppKit
import LapianCore
import SwiftUI
import UniformTypeIdentifiers

/// 整个窗口：顶上一条（片名、三个界面、同步状态），中间是当前界面，底下一行按键提示。
struct RootView: View {
    @Bindable var app: AppState
    @State private var dropping = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
                .background(WindowFinder())
            VStack(spacing: 0) {
                TopBar(app: app)
                Group {
                    if app.project == nil {
                        Welcome(app: app)
                    } else {
                        switch app.workspace {
                        case .split: SplitWorkspace(app: app)
                        case .annotate: AnnotateWorkspace(app: app)
                        case .scenes: ScenesWorkspace(app: app)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HintBar(app: app)
            }
            .ignoresSafeArea(.container, edges: .top)

            if dropping {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Theme.accent, lineWidth: 2)
                    .padding(8)
                    .allowsHitTesting(false)
            }
            VStack {
                Spacer()
                if let banner = app.banner {
                    Text(banner.text)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(white: 0.16), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line))
                        .padding(.bottom, bannerLift)
                        .transition(.opacity)
                        .id(banner.id)
                }
            }
            .animation(.easeOut(duration: 0.15), value: app.banner)
            .allowsHitTesting(false)

            if let busy = app.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.system(size: 12)).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(white: 0.16), in: Capsule())
            }
        }
        .id(app.english)            // 换语言：整个界面重画一遍
        .frame(minWidth: 1040, minHeight: 660)
        .preferredColorScheme(.dark)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in await app.openAny(url) }
            }
            return true
        }
        .sheet(item: $app.sheet) { kind in
            Group {
                switch kind {
                case .library: LibrarySheet(app: app)
                case .setup: SetupSheet(app: app)
                case .sync: SyncSheet(app: app)
                case .shortcuts: ShortcutsSheet(app: app)
                case .mode: ModeSheet(app: app)
                }
            }
            .id(app.english)
            // 第一次用、还没选使用方式的时候，这个面板关不掉：得先选
            .interactiveDismissDisabled(kind == .mode && app.mode == nil)
        }
        .alert(app.alert?.title ?? "",
               isPresented: Binding(get: { app.alert != nil }, set: { if !$0 { app.alert = nil } }),
               presenting: app.alert) { info in
            Button(info.primary) { info.action?() }
            if let secondary = info.secondary {
                Button(secondary) { info.secondaryAction?() }
            }
        } message: { info in
            Text(info.message)
        }
        .onChange(of: app.workspace) { releaseFocus() }
        .onChange(of: app.project?.id) { releaseFocus() }
    }

    /// 提示条离窗口底多高：拆分里要让开进度条（刚落的刀就在那上面），亮着前后帧时让开那一排。
    private var bannerLift: CGFloat {
        if app.stripShown { return FrameStrip.height(app) + 42 }
        if app.project != nil, app.workspace == .split { return SplitWorkspace.transportHeight + 42 }
        return 44
    }

    /// 换界面后别让光标自己跑进输入框，不然快捷键会变成打字。
    private func releaseFocus() {
        DispatchQueue.main.async { Focus.clear() }
    }
}

private struct TopBar: View {
    @Bindable var app: AppState

    var body: some View {
        ZStack {
            if app.project != nil {
                HStack(spacing: 4) {
                    ForEach(Workspace.allCases) { workspace in
                        let on = app.workspace == workspace
                        HStack(spacing: 6) {
                            Text("\(workspace.rawValue + 1)")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(on ? Theme.accent : Theme.faint)
                            Text(workspace.title)
                                .font(.system(size: 13, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? Theme.text : Theme.dim)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(on ? Color.white.opacity(0.09) : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                        .onTapGesture { app.workspace = workspace }
                    }
                }
            }
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Text(app.project?.title ?? "CutCut")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.faint)
                }
                .contentShape(Rectangle())
                .onTapGesture { app.sheet = .library }
                .help(L("最近的工作目录（⌘L）", "Recent work folders (⌘L)"))
                Spacer()
                LanguageSwitch(app: app).padding(.trailing, 8)
                if app.mode == .local {
                    // 本地使用：没有同步这回事，这里只写着「本地」
                    HStack(spacing: 5) {
                        Image(systemName: Glyph.local).font(.system(size: 10)).foregroundStyle(Theme.faint)
                        Text(L("本地", "Local")).font(.system(size: 11)).foregroundStyle(Theme.dim)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { app.sheet = .sync }
                    .help(L("本地使用：不联网。点这里导出、导入工作文件", "Local use: nothing goes online. Click to export or import a work file"))
                    .background(Zone(kind: .mark, tag: "使用方式"))
                } else {
                    HStack(spacing: 6) {
                        Circle().fill(syncColor).frame(width: 6, height: 6)
                        Text(app.sync.label).font(.system(size: 11)).foregroundStyle(Theme.dim)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { app.sheet = .sync }
                    .help(app.sync.detail)
                }
            }
            .padding(.leading, 82)
            .padding(.trailing, 16)
        }
        .frame(height: 40)
    }

    private var syncColor: Color {
        switch app.sync.status {
        case .idle: return Color(red: 0.35, green: 0.8, blue: 0.5)
        case .pending, .syncing: return Theme.accent
        case .offline: return Theme.faint
        case .failed: return Theme.warn
        case .notSet: return Theme.faint
        }
    }
}

/// 中文 / 英文，点一下就换。
struct LanguageSwitch: View {
    @Bindable var app: AppState

    var body: some View {
        HStack(spacing: 1) {
            ForEach([false, true], id: \.self) { english in
                let on = app.english == english
                Text(english ? "EN" : "中")
                    .font(.system(size: 10, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Theme.text : Theme.faint)
                    .frame(width: 26, height: 16)
                    .background(on ? Color.white.opacity(0.14) : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                    .onTapGesture { app.english = english }
                    .background(Zone(kind: .mark, tag: english ? "语言 EN" : "语言 中"))
            }
        }
        .padding(1)
        .background(Color.white.opacity(0.055), in: Capsule())
        .help("中文 / English")
    }
}

/// 底下的一行提示：现在这个界面最常用的几个键。
/// 尽量只用键帽和小图标，不写字；鼠标在某一条上停一下，会用完整的话说它是做什么的。
private struct HintBar: View {
    let app: AppState

    var body: some View {
        HStack(spacing: 20) {
            ForEach(hints) { HintView(hint: $0) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var hints: [Hint] {
        let all = Hint(keys: ["?"], icons: [Glyph.all], tip: L("全部快捷键", "All shortcuts"))
        guard app.project != nil else {
            return [Hint(keys: ["⌘O"], icons: [Glyph.folder], tip: L("打开工作目录", "Open a work folder")),
                    Hint(keys: ["⌘L"], icons: [Glyph.library], tip: L("最近的工作目录", "Recent work folders")), all]
        }
        let play = Hint(keys: ["␣"], icons: [Glyph.play], tip: L("空格：播放 / 暂停", "Space: play / pause"))
        let frame = Hint(lead: Glyph.swipe, keys: ["← →"], text: L("1 帧", "1f"),
                         tip: L("双指左右滑，或者按 ← →：前后走 1 帧", "Two-finger swipe, or ← →: step 1 frame"))
        let second = Hint(lead: Glyph.swipe, keys: ["⌘ ← →"], text: L("1 秒", "1s"),
                          tip: L("按住 ⌘ 双指滑，或者按 ⌘← ⌘→：前后走 1 秒", "⌘ + two-finger swipe, or ⌘← ⌘→: step 1 second"))
        switch app.workspace {
        case .split:
            return [
                play,
                Hint(keys: ["C"], icons: [Glyph.cut],
                     tip: L("落一刀，朝向和前一刀相反", "Cut — facing the opposite way of the previous cut")),
                Hint(keys: ["C", "← →"], press: .hold, text: "] [",
                     tip: L("按住 C，按 ← → 选这一刀朝左 ] 还是朝右 [，松开落刀", "Hold C, press ← → to choose ] or [, release to cut")),
                Hint(keys: ["V"], press: .hold, icons: [Glyph.frames],
                     tip: L("按住 V：看当前帧和它前后的帧", "Hold V: see this frame and the frames around it")),
                Hint(keys: ["⌫"], icons: [Glyph.cut, Glyph.undo], tip: L("去掉前一刀", "Remove the previous cut")),
                frame, second,
                Hint(keys: ["↑ ↓"], icons: [Glyph.previous, Glyph.next], tip: L("上一个 / 下一个切点", "Previous / next cut")),
                Hint(keys: ["− ="], icons: [Glyph.zoom],
                     tip: L("进度条长短：全片 / 3 分钟", "Timeline zoom: all / 3 min")),
                all,
            ]
        case .annotate:
            return [
                play,
                Hint(keys: ["↑ ↓"], icons: [Glyph.shot], tip: L("上一个 / 下一个片段", "Previous / next segment")),
                Hint(keys: ["↩"], icons: [Glyph.write], tip: L("写描述；写完再按 ↩", "Write the description; press ↩ again when done")),
                Hint(keys: ["Q", "W", "E", "R"], icons: [Glyph.cycle],
                     tip: L("景别 / 角度 / 运镜 / 进入方式，轮着换（加 ⇧ 往回）",
                            "Size / angle / movement / transition — cycle through (⇧ to go back)")),
                frame, second, all,
            ]
        case .scenes:
            return [
                Hint(keys: ["← →"], icons: [Glyph.shot], tip: L("上一个 / 下一个镜头", "Previous / next shot")),
                Hint(keys: ["⇧ ← →"], icons: [Glyph.shot, Glyph.more], tip: L("连着选", "Extend the selection")),
                Hint(keys: ["G"], icons: [Glyph.scene], tip: L("把选中的镜头归成一场", "Group the selected shots into a scene")),
                Hint(keys: ["↩"], icons: [Glyph.write], tip: L("写场名", "Write the scene title")),
                Hint(keys: ["↑ ↓"], icons: [Glyph.list], tip: L("上一场 / 下一场", "Previous / next scene")),
                Hint(keys: ["␣"], icons: [Glyph.play], tip: L("空格：播放选中的", "Space: play the selection")),
                all,
            ]
        }
    }
}

/// 还没打开片子时。
private struct Welcome: View {
    let app: AppState

    var body: some View {
        VStack(spacing: 30) {
            VStack(spacing: 10) {
                Text(L("把工作目录拖进来", "Drop a work folder here"))
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(L("一个文件夹，里面放一部片子的影片。或者按 ⌘O 选择", "A folder holding one film's video. Or press ⌘O to choose"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
            }
            if !app.entries.isEmpty {
                VStack(spacing: 2) {
                    ForEach(app.entries) { entry in
                        ProjectRow(entry: entry, current: false)
                            .onTapGesture { Task { await app.openFolder(entry.folder) } }
                    }
                }
                .frame(width: 420)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 一个工作目录一行。
struct ProjectRow: View {
    let entry: ProjectEntry
    let current: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(current ? Theme.accent : Color.clear).frame(width: 5, height: 5)
            Text(entry.project.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Spacer()
            Text(summary)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Theme.faint)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(hovering ? Color.white.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(entry.folder.path)
    }

    private var summary: String {
        let project = entry.project
        let shots = project.segments.filter { $0.kind == .shot }.count
        let scenes = project.segments.filter { $0.scene?.real == true }.count
        let formatter = DateFormatter()
        formatter.dateFormat = L("M月d日 HH:mm", "MMM d HH:mm")
        formatter.locale = Locale(identifier: Lang.english ? "en_US" : "zh_CN")
        var parts = [L("\(shots) 个镜头", shots == 1 ? "1 shot" : "\(shots) shots")]
        if scenes > 0 { parts.append(L("\(scenes) 场", scenes == 1 ? "1 scene" : "\(scenes) scenes")) }
        parts.append(formatter.string(from: project.modifiedAt))
        return parts.joined(separator: "　")
    }
}
