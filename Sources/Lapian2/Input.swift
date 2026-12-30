import AppKit
import LapianCore

/// 键盘和触控板。主要操作都不靠鼠标：
/// 键盘管切、合并、切换；触控板双指左右滑是「搓片子」——平时一格 1 帧，按住 ⌘ 一格 1 秒，每格震一下。
/// ← → 也一样：平时 1 帧，按住 ⌘ 是 1 秒。
/// 有两个键是要按住的：C 抬刀（松开落刀，按着时 ← → 选朝向），V 看前后帧。
/// 标记里 Q W E R 轮着换景别、角度、运镜、进入方式；镜头里变了，⌥Q ⌥W ⌥E 往后接一段。
@MainActor
enum Input {
    private enum Axis { case undecided, horizontal, vertical }
    private static var axis: Axis = .undecided
    private static var travelled: CGFloat = 0
    private static var pinch: CGFloat = 0
    /// 手指滑过多少距离算一格。
    private static let notch: CGFloat = 16
    /// 应用的主窗口（片子所在的那个）。
    static weak var mainWindow: NSWindow?

    static func install(_ app: AppState) {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handleKey(event, app) ? nil : event }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
            MainActor.assumeIsolated { handleKeyUp(event, app) ? nil : event }
        }
        // 按着 C 或 V 的时候窗口切走了，就收不到松开的那一下：当作收刀、不看了
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    app.sheatheKnife()
                    app.endPeek()
                }
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { handleScroll(event, app) ? nil : event }
        }
        NSEvent.addLocalMonitorForEvents(matching: .magnify) { event in
            MainActor.assumeIsolated { handlePinch(event, app) ? nil : event }
        }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated { leaveFieldIfClickedElsewhere(event) }
            return event
        }
    }

    /// 正在输入框里打字时，点一下别的地方（画面、列表、空白处）就离开输入框，键盘回到快捷键。
    private static func leaveFieldIfClickedElsewhere(_ event: NSEvent) {
        guard let window = event.window, isMain(window),
              window.firstResponder is NSTextView, let content = window.contentView else { return }
        var view = content.hitTest(event.locationInWindow)
        while let current = view {
            if current is NSTextView || current is NSTextField { return }
            view = current.superview
        }
        window.makeFirstResponder(nil)
    }

    private static func ready(_ event: NSEvent, _ app: AppState) -> NSWindow? {
        // 只管主窗口里的操作；选文件的面板、弹出的提示都不管
        guard app.project != nil, app.sheet == nil, app.alert == nil,
              let window = event.window, isMain(window) else { return nil }
        return window
    }

    static func isMain(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.sheetParent == nil && window.attachedSheet == nil
    }

    // MARK: 键盘

    private static func handleKey(_ event: NSEvent, _ app: AppState) -> Bool {
        guard let window = ready(event, app) else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.control) { return false }
        if flags.contains(.option) {
            // ⌥ 只管一件事：标记里 ⌥Q ⌥W ⌥E 往后接一段（镜头里的过渡），加 ⇧ 退掉一段。打字的时候不管
            guard !flags.contains(.command), !(window.firstResponder is NSTextView) else { return false }
            return dispatch(event.keyCode, shift: flags.contains(.shift), command: false, option: true, app)
        }
        if let editor = window.firstResponder as? NSTextView {
            // 正在输入框里：字都交给输入框，只管两个键——
            // Esc：离开输入框；↩：写完了，离开输入框（要换行按 ⌥↩）。
            // 拼音还没选字时，这两个键是输入法的（取消拼音 / 直接上屏），不管
            guard !editor.hasMarkedText() else { return false }
            if event.keyCode == 53 {
                window.makeFirstResponder(nil)
                return true
            }
            if event.keyCode == 36 || event.keyCode == 76, !flags.contains(.shift) {
                // 先让输入框自己收到回车（「其他」那种小框要靠它确认），下一刻再离开
                DispatchQueue.main.async {
                    if window.firstResponder is NSTextView { window.makeFirstResponder(nil) }
                }
            }
            return false
        }
        if !flags.contains(.command), held(event, app) { return true }
        return dispatch(event.keyCode, shift: flags.contains(.shift), command: flags.contains(.command), app)
    }

    /// 要按住的两个键：C 抬刀，V 看前后帧。刀举着的时候，← → 是选朝向，Esc 是收刀。
    private static func held(_ event: NSEvent, _ app: AppState) -> Bool {
        guard app.workspace != .scenes else { return false }
        switch event.keyCode {
        case 8:                                                 // C
            if !event.isARepeat { app.raiseKnife() }
            return true
        case 9:                                                 // V
            if !event.isARepeat { app.beginPeek() }
            return true
        default:
            if app.stripShown, event.keyCode == 27 || event.keyCode == 24 {
                app.changeStripSize(event.keyCode == 24 ? 1 : -1)   // − ＝：前后帧小一档 / 大一档
                return true
            }
            guard app.knife != nil else { return false }
            switch event.keyCode {
            case 123: app.turnKnife(.left)                      // ←
            case 124: app.turnKnife(.right)                     // →
            case 53: app.sheatheKnife()                         // Esc
            default: break                                      // 刀举着的时候，别的键先不管
            }
            return true
        }
    }

    private static func handleKeyUp(_ event: NSEvent, _ app: AppState) -> Bool {
        switch event.keyCode {
        case 8 where app.knife != nil:                          // 松开 C：落刀
            app.dropKnife()
            return true
        case 9 where app.peeking:                               // 松开 V
            app.endPeek()
            return true
        default:
            return false
        }
    }

    /// 按键码而不是按字符判断，开着中文输入法也照样管用。
    static func dispatch(_ code: UInt16, shift: Bool, command: Bool, option: Bool = false, _ app: AppState) -> Bool {
        if option {
            guard app.workspace == .annotate,
                  let aspect = Aspect.allCases.first(where: { $0.code == code && $0.flows }) else { return false }
            if shift { app.retract(aspect) } else { app.extend(aspect) }
            return true
        }
        if command {
            switch code {
            case 123: app.nudge(-1, bySecond: true)             // ⌘←  一秒
            case 124: app.nudge(1, bySecond: true)              // ⌘→
            default: return false
            }
            return true
        }
        let ws = app.workspace
        switch code {
        case 49: app.player.togglePlay()                        // 空格
        case 123:                                               // ←  一帧（分场里是换镜头）
            if ws == .scenes { app.moveCard(-1, extend: shift) } else { app.nudge(-1, bySecond: false) }
        case 124:                                               // →
            if ws == .scenes { app.moveCard(1, extend: shift) } else { app.nudge(1, bySecond: false) }
        case 43: app.nudge(-1, bySecond: false)                 // ,  一帧（哪个界面都一样）
        case 47: app.nudge(1, bySecond: false)                  // .
        case 126: app.goPrevious()                              // ↑
        case 125: app.goNext()                                  // ↓
        case 18: app.workspace = .split                         // 1
        case 19: app.workspace = .annotate                      // 2
        case 20: app.workspace = .scenes                        // 3
        case 8:                                                 // C
            guard ws != .scenes else { return false }
            app.cutHere()
        case 51:                                                // ⌫
            guard ws != .scenes else { return false }
            if ws == .split { app.removeLastKnife() } else { app.mergeWithPrevious() }
        case 33:                                                // [
            guard ws != .scenes else { return false }
            app.trimStartHere()
        case 30:                                                // ]
            guard ws != .scenes else { return false }
            app.trimEndHere()
        case 46:                                                // M
            guard ws == .annotate else { return false }
            app.addMark()
        case 36, 76:                                            // ↩
            if ws == .annotate {
                app.focusDescription += 1
            } else if ws == .scenes {
                app.focusSceneTitle += 1
            } else {
                return false
            }
        case 37:                                                // L
            guard ws != .split else { return false }
            app.player.loop.toggle()
            app.show(app.player.loop ? L("循环播放：开", "Loop: on") : L("循环播放：关", "Loop: off"))
        case 27:                                                // -
            guard ws == .split else { return false }
            app.changeZoom(-1)
        case 24:                                                // =
            guard ws == .split else { return false }
            app.changeZoom(1)
        case 5:                                                 // G
            guard ws == .scenes else { return false }
            app.groupSelection()
        case 1:                                                 // S
            guard ws == .scenes else { return false }
            app.startSceneAtSelection()
        case 0:                                                 // A
            guard ws == .scenes else { return false }
            app.toggleAct()
        case 12, 13, 14, 15:                                    // Q W E R：景别、角度、运镜、进入方式
            guard ws == .annotate, let aspect = Aspect.allCases.first(where: { $0.code == code }) else { return false }
            app.cycle(aspect, backward: shift)
        case 53:                                                // Esc：箭头亮着就熄掉
            guard app.armed != nil else { return false }
            app.disarm()
        case 17:                                                // T 类型
            guard ws == .annotate else { return false }
            app.cycleKind(backward: shift)
        case 44 where shift:                                    // ?
            app.sheet = .shortcuts
        default:
            return false
        }
        return true
    }

    // MARK: 触控板 / 滚轮

    private static func handleScroll(_ event: NSEvent, _ app: AppState) -> Bool {
        guard ready(event, app) != nil, app.hasVideo else { return false }
        // 平时一格一帧，按着 ⌘ 一格一秒
        let bySecond = event.modifierFlags.contains(.command)

        guard event.hasPreciseScrollingDeltas else {
            // 普通鼠标滚轮：指针在画面或进度条上时一格一步，在列表上照常滚动
            guard ZoneView.contains(event, .stage) else { return false }
            let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                ? event.scrollingDeltaY : event.scrollingDeltaX
            if delta != 0 { app.nudge(delta < 0 ? 1 : -1, bySecond: bySecond) }
            return true
        }

        // 手指离开后的惯性：搓片子时不算数（停得住才准），滚列表时照常
        if !event.momentumPhase.isEmpty { return axis == .horizontal }

        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            // 一次滑动只认一个方向：横着是搓片子，竖着是滚列表
            axis = ZoneView.contains(event, .pass) ? .vertical : .undecided
            travelled = 0
        }
        if axis == .undecided {
            let dx = abs(event.scrollingDeltaX), dy = abs(event.scrollingDeltaY)
            guard dx + dy >= 1 else { return false }
            axis = dx > dy ? .horizontal : .vertical
        }
        guard axis == .horizontal else { return false }

        // 换算成手指的方向：手指往右 = 往后走
        var dx = event.scrollingDeltaX
        if !event.isDirectionInvertedFromDevice { dx = -dx }
        if app.reverseScrub { dx = -dx }
        travelled += dx
        while abs(travelled) >= notch {
            let direction = travelled > 0 ? 1 : -1
            travelled -= CGFloat(direction) * notch
            step(direction, bySecond: bySecond, app)
        }
        return true
    }

    /// 走一格，并让触控板震一下。
    static func step(_ direction: Int, bySecond: Bool, _ app: AppState) {
        app.nudge(direction, bySecond: bySecond)
        NSHapticFeedbackManager.defaultPerformer.perform(bySecond ? .levelChange : .alignment,
                                                         performanceTime: .now)
    }

    /// 拆分界面里双指捏合 / 张开：进度条缩小 / 放大一档。亮着前后帧的时候，改的是帧的大小。
    private static func handlePinch(_ event: NSEvent, _ app: AppState) -> Bool {
        guard ready(event, app) != nil, app.hasVideo, app.workspace == .split || app.stripShown else { return false }
        if event.phase.contains(.began) { pinch = 0 }
        pinch += event.magnification
        guard abs(pinch) > 0.3 else { return true }
        let direction = pinch > 0 ? 1 : -1
        pinch = 0
        if app.stripShown {
            app.changeStripSize(direction)
        } else {
            app.changeZoom(direction)
        }
        return true
    }
}

/// 标出窗口里的几种区域：
/// stage —— 画面和进度条，鼠标滚轮在这上面是走片子；
/// pass  —— 自己要横向滚动的地方（底部的片段条），双指横滑在这上面不走片子；
/// mark  —— 什么也不管，只是起个名字，自检时用来找到它。
final class ZoneView: NSView {
    enum Kind { case stage, pass, mark }
    private static var zones = NSHashTable<ZoneView>.weakObjects()
    let kind: Kind
    var label: String?

    init(kind: Kind, label: String? = nil) {
        self.kind = kind
        self.label = label
        super.init(frame: .zero)
        ZoneView.zones.add(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 现在窗口里所有标出来的区域（自检用）。
    static var all: [ZoneView] { zones.allObjects }

    static func contains(_ event: NSEvent, _ kind: Kind) -> Bool {
        zones.allObjects.contains { zone in
            zone.kind == kind && zone.window === event.window && zone.window != nil
                && !zone.isHiddenOrHasHiddenAncestor
                && zone.convert(zone.bounds, to: nil).contains(event.locationInWindow)
        }
    }
}
