import AVFoundation
import AppKit
import LapianCore

/// 自检用：照着一个脚本文件里的步骤自动操作，并把窗口拍下来。
/// 只有设置了环境变量 LAPIAN_DEBUG_SCRIPT 才会运行，平时完全不起作用。
@MainActor
enum DebugScript {
    static func runIfAny(_ app: AppState) async {
        guard let path = AppPaths.env["LAPIAN_DEBUG_SCRIPT"],
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        let logURL = URL(fileURLWithPath: path + ".log")
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            try? (log.joined(separator: "\n") + "\n").write(to: logURL, atomically: true, encoding: .utf8)
        }
        note("开始")
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let command = parts[0]
            let arg = parts.count > 1 ? parts[1] : ""
            let words = arg.split(separator: " ").map(String.init)
            switch command {
            case "open":
                await app.openAny(URL(fileURLWithPath: arg))
            case "entry":
                if let entry = app.entries.first(where: { $0.project.title == arg }) {
                    await app.openFolder(entry.folder)
                } else {
                    note("没有工程：\(arg)")
                }
            case "attach":
                await app.attachVideo(URL(fileURLWithPath: arg))
            case "replace":
                await app.replaceSource(with: URL(fileURLWithPath: arg))
            case "close":
                app.closeProject()
            case "wait":
                try? await Task.sleep(for: .seconds(Double(arg) ?? 1))
            case "ws":
                if let n = Int(arg), let workspace = Workspace(rawValue: n - 1) { app.workspace = workspace }
            case "seek":
                app.player.seek(to: Double(arg) ?? 0)
            case "key":
                // key 8 / key 124 shift / key 124 cmd / key 12 alt
                let handled = Input.dispatch(UInt16(words.first ?? "") ?? 0, shift: words.contains("shift"),
                                             command: words.contains("cmd"), option: words.contains("alt"), app)
                if !handled { note("没有处理按键：\(arg)") }
            case "swipe":
                // swipe 3（三帧） / swipe -2 cmd（往回两秒）
                let count = Int(words.first ?? "") ?? 0
                for _ in 0..<abs(count) {
                    Input.step(count > 0 ? 1 : -1, bySecond: words.contains("cmd"), app)
                    try? await Task.sleep(for: .milliseconds(150))
                }
            case "keydown", "keyup":
                // 真的发一个按键事件，把键盘那一层也走一遍：keydown 8 / keydown 8 repeat / keyup 8 / keydown 12 alt shift
                guard let window = Input.mainWindow, let code = UInt16(words.first ?? "") else {
                    note("发不了按键：\(arg)")
                    break
                }
                var modifiers: NSEvent.ModifierFlags = []
                if words.contains("alt") { modifiers.insert(.option) }
                if words.contains("shift") { modifiers.insert(.shift) }
                if let event = NSEvent.keyEvent(
                    with: command == "keydown" ? .keyDown : .keyUp, location: .zero, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: "", charactersIgnoringModifiers: "", isARepeat: words.contains("repeat"), keyCode: code) {
                    NSApp.sendEvent(event)
                }
            case "strip":
                // 前后帧那一排现在排了多少帧、多大、取到了几张
                let shown = FrameStrip.shown
                let size = shown.first?.rect.size ?? .zero
                let crop = app.frameCrop
                let got = shown.filter { app.thumbs.cachedFrame($0.start) != nil }.count
                let offsets = shown.map(\.offset)
                note(String(format: "前后帧：排了 %d 帧（%d…+%d）　每帧 %.0f×%.0f　取到 %d 张　画面区域 左%.1f%% 上%.1f%% 宽%.1f%% 高%.1f%%",
                            shown.count, offsets.min() ?? 0, offsets.max() ?? 0, size.width, size.height, got,
                            crop.minX * 100, crop.minY * 100, crop.width * 100, crop.height * 100))
            case "click":
                // 真的在前后帧里离当前帧 N 帧的那一格上点一下鼠标
                guard let window = Input.mainWindow, let offset = Int(words.first ?? ""),
                      let slot = FrameStrip.shown.first(where: { $0.offset == offset }),
                      let zone = ZoneView.all.first(where: {
                          $0.window === window && !$0.isHiddenOrHasHiddenAncestor
                              && abs($0.bounds.height - FrameStrip.height(app)) < 1
                      }) else {
                    note("点不了：\(arg)")
                    break
                }
                let local = NSPoint(x: slot.rect.midX,
                                    y: zone.isFlipped ? slot.rect.midY : zone.bounds.height - slot.rect.midY)
                let point = zone.convert(local, to: nil)
                func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                    NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
                }
                // 自检时窗口不抢到最前面（不打扰正在用电脑的人），系统不会把点击交给不在最前的窗口，
                // 所以直接交给点击位置底下的那个视图：之后界面自己怎么认这一下，和真的点击一样
                guard let content = window.contentView,
                      let under = content.hitTest(content.superview?.convert(point, from: nil) ?? point) else {
                    note("点不了：那里没有东西")
                    break
                }
                if let down = mouse(.leftMouseDown) { under.mouseDown(with: down) }
                try? await Task.sleep(for: .milliseconds(120))
                if let up = mouse(.leftMouseUp) { under.mouseUp(with: up) }
            case "lang":
                // lang en / lang zh：换界面语言
                app.english = arg == "en"
            case "zoom":
                // zoom 180：直接换到那一档；zoom + / zoom -：像按 = / - 一样换一档
                if arg == "+" || arg == "-" {
                    app.changeZoom(arg == "+" ? 1 : -1)
                } else {
                    app.setZoom(Double(arg) ?? 0)
                }
            case "pointer":
                // 假装鼠标停在放大的进度条上某个位置（从左到右的比例）；pointer off 是挪开
                if let ratio = Double(arg), let window = Input.mainWindow,
                   let zone = ZoneView.all.first(where: { $0.label == "拆分进度条" && $0.window === window }) {
                    app.barPointer = zone.bounds.width * ratio
                } else {
                    app.barPointer = nil
                }
            case "hoverknife":
                // 假装鼠标停在前后帧里的一把刀上：hoverknife 2805.04 ]　　hoverknife off
                if let t = Double(words.first ?? ""), words.count >= 2 {
                    let facing: Facing = words[1] == "[" ? .right : .left
                    let all = app.project?.knives(duration: app.duration) ?? []
                    let found = all.filter { $0.facing == facing && !$0.fixed }.min { abs($0.t - t) < abs($1.t - t) }
                    app.hoverKnife = found.map { Knife(t: app.player.frameStart($0.t + 0.001), facing: facing) }
                    note("停在：" + (found.map { "\($0.facing.glyph)\(Timecode.frames($0.t, fps: app.player.fps))" } ?? "没找到"))
                } else {
                    app.hoverKnife = nil
                }
            case "bar":
                // 进度条现在显示哪一段
                let window = app.barWindow
                let span = window.upperBound - window.lowerBound
                note(String(format: "进度条：%@　显示 %@ – %@（%.1f 秒）　播放头在 %.1f%%　%@",
                            AppState.zoomName(app.barZoom), Timecode.clock(window.lowerBound),
                            Timecode.clock(window.upperBound), span,
                            (app.player.time - window.lowerBound) / max(span, 0.001) * 100,
                            app.barHold == nil ? "跟着播放头" : "按着不动"))
            case "tap", "drag":
                // 真的用鼠标在起了名字的那块区域上点一下 / 拖一段（位置是从左到右的比例）：
                // tap 档位 180　　tap 拆分进度条 0.9　　drag 全片位置条 0.2 0.6
                // 名字里可以有空格：先拿整句去找，找不到就从后面一个词一个词地去掉（去掉的是位置）
                guard let window = Input.mainWindow else { break }
                var found: (zone: ZoneView, rest: [String])?
                for keep in stride(from: words.count, through: 1, by: -1) {
                    let name = words[0..<keep].joined(separator: " ")
                    if let zone = ZoneView.all.first(where: {
                        $0.label == name && $0.window === window && !$0.isHiddenOrHasHiddenAncestor
                    }) {
                        found = (zone, Array(words[keep...]))
                        break
                    }
                }
                guard let (zone, rest) = found else {
                    note("找不到：\(arg)")
                    break
                }
                let numbers = rest.compactMap { Double($0) }.filter { $0 >= 0 && $0 <= 1 }
                let from = numbers.first ?? 0.5
                let to = command == "drag" ? (numbers.count > 1 ? numbers[1] : from) : from
                func spot(_ fraction: Double) -> NSPoint {
                    zone.convert(NSPoint(x: zone.bounds.minX + zone.bounds.width * fraction, y: zone.bounds.midY), to: nil)
                }
                func mouseAt(_ type: NSEvent.EventType, _ fraction: Double) -> NSEvent? {
                    NSEvent.mouseEvent(with: type, location: spot(fraction), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
                }
                guard let content = window.contentView,
                      let under = content.hitTest(content.superview?.convert(spot(from), from: nil) ?? spot(from)) else {
                    note("点不了：那里没有东西")
                    break
                }
                if let down = mouseAt(.leftMouseDown, from) { under.mouseDown(with: down) }
                try? await Task.sleep(for: .milliseconds(120))
                if command == "drag" {
                    for i in 1...8 {
                        let fraction = from + (to - from) * Double(i) / 8
                        if let move = mouseAt(.leftMouseDragged, fraction) { under.mouseDragged(with: move) }
                        try? await Task.sleep(for: .milliseconds(60))
                    }
                    if rest.contains("hold") { break }       // 先不松手，看按着的时候是什么样
                }
                if let up = mouseAt(.leftMouseUp, to) { under.mouseUp(with: up) }
            case "zorder":
                // 前后帧那一排是不是压在视频上面：看它们在同一个上级视图里谁排在后面（后面的画在上面）
                note(zorder(app))
            case "raise":
                // 按下 C 不放；turn left / turn right 选朝向；drop 松开；sheathe 收刀
                app.raiseKnife()
            case "turn":
                app.turnKnife(arg == "right" ? .right : .left)
            case "drop":
                app.dropKnife()
            case "sheathe":
                app.sheatheKnife()
            case "peek":
                if arg == "off" { app.endPeek() } else { app.beginPeek() }
            case "play":
                app.player.togglePlay()
            case "knives":
                // 把时间 a 到 b 之间的刀写出来（带帧号）
                let a = Double(words.first ?? "") ?? 0, b = Double(words.last ?? "") ?? app.duration
                // 没配上的刀后面带一个 !
                let list = (app.project?.knives(duration: app.duration) ?? []).filter { $0.t >= a && $0.t <= b }
                let lone = { (knife: Knife) in
                    app.project?.isUnpaired(knife, duration: app.duration, tolerance: app.player.frameDuration * 0.5) == true
                }
                note("刀：" + list.map { "\($0.facing.glyph)\(Timecode.frames($0.t, fps: app.player.fps))\(lone($0) ? "!" : "")" }.joined(separator: " ")
                     + "　片段：" + app.layout.segments.filter { $0.end >= a && $0.start <= b }.map(\.label).joined(separator: "｜"))
            case "chip":
                // chip size 全景 / chip size 近景 shift（按着 ⇧ 点：往后接一段）
                if let aspect = Aspect(rawValue: words.first ?? ""), words.count >= 2 {
                    app.pick(aspect, words[1], then: words.contains("shift"))
                }
            case "then":
                // then size：点行尾的箭头
                if let aspect = Aspect(rawValue: arg) { app.toggleArmed(aspect) }
            case "unstage":
                // unstage size 0：点链上的第几段，去掉它
                if let aspect = Aspect(rawValue: words.first ?? ""), words.count >= 2, let index = Int(words[1]) {
                    app.removeStage(aspect, at: index)
                }
            case "desc":
                if let id = app.currentID { app.setField(id, \.desc, arg) }
            case "scenetitle":
                if let id = app.selectedSceneID { app.setSceneTitle(id, arg) }
            case "scenenote":
                if let id = app.selectedSceneID { app.setSceneNote(id, arg) }
            case "card":
                // card 3 / card 5 shift
                let list = app.workable
                if let i = Int(words.first ?? ""), list.indices.contains(i) {
                    app.clickCard(list[i].id, extend: words.contains("shift"))
                }
            case "undo":
                app.undo()
            case "sheet":
                app.sheet = SheetKind(rawValue: arg)
            case "dismiss":
                app.alert = nil
            case "confirm":
                // 点提示上的第二个按钮（「覆盖」这一类）
                let action = app.alert?.secondaryAction
                app.alert = nil
                action?()
            case "menus":
                // 菜单栏前三个菜单里都有什么（确认菜单项在、写法对）
                let menus = (NSApp.mainMenu?.items ?? []).prefix(3)
                for menu in menus {
                    // 菜单平时等到点开才重画：这里替它点开一下
                    if let submenu = menu.submenu {
                        submenu.delegate?.menuNeedsUpdate?(submenu)
                        submenu.update()
                    }
                    let items = (menu.submenu?.items ?? []).filter { !$0.isSeparatorItem }.map { item in
                        item.keyEquivalent.isEmpty ? item.title : "\(item.title)[\(item.keyEquivalentModifierMask.contains(.shift) ? "⇧" : "")⌘\(item.keyEquivalent)]"
                    }
                    note("菜单「\(menu.title)」：" + items.joined(separator: "｜"))
                }
            case "mode":
                // mode local / mode online：像在「怎么用 CutCut」面板上点了那一张
                if let chosen = UseMode(rawValue: arg) { await app.chooseMode(chosen) }
            case "exportwork":
                app.exportWork(to: URL(fileURLWithPath: arg))
            case "importwork":
                await app.importWork(from: URL(fileURLWithPath: arg))
            case "sync":
                await app.sync.syncNow()
            case "entries":
                note("工作目录：" + app.entries.map { "\($0.project.title)(\($0.project.segments.count)段)" }.joined(separator: "，"))
            case "setup":
                // setup <远程仓库地址>：「建立项目」面板开着时，像填了地址点「建立」一样
                app.setup?.address = arg
                await app.runSetup()
                if let info = app.setup, app.sheet == .setup {
                    if let problem = info.problem {
                        note("建立：没成｜\(problem.replacingOccurrences(of: "\n", with: " ｜ "))")
                    } else if info.key != nil {
                        note("建立：要先把钥匙加到 GitHub（\(info.keyPage?.absoluteString ?? "没有页面")）")
                    } else {
                        note("建立：没成，也没说原因")
                    }
                } else {
                    note("建立：成了")
                }
            case "look":
                // look：「建立项目」面板上现在哪几样有问题
                if let info = app.setup {
                    app.setup?.address = arg
                    await app.refreshSetup()
                    let problems = WorkDir.problems(app.setup?.look ?? info.look, gitInstalled: info.gitInstalled, remote: arg,
                                                    mode: info.mode)
                    note("检查：" + (problems.isEmpty ? (info.mode == .local ? "影片没问题" : "三样都齐了")
                                                      : problems.map(\.text).joined(separator: " ｜ ")))
                } else {
                    note("检查：没有开着「建立项目」")
                }
            case "check":
                note("远程：\(await app.sync.check())")
            case "forget":
                if let entry = app.entries.first(where: { $0.project.title == arg }) { app.forgetEntry(entry) }
            case "export":
                app.exportCSV(to: URL(fileURLWithPath: arg))
            case "state":
                note(state(app))
            case "snap":
                note(snap(arg, app))
            case "quit":
                note("退出")
                // 面板或者提示开着的时候系统不让退出：先收起来
                app.sheet = nil
                app.alert = nil
                try? await Task.sleep(for: .milliseconds(600))
                RunLoop.main.perform(inModes: [.common]) { NSApp.terminate(nil) }
                return
            default:
                note("看不懂：\(line)")
            }
        }
        note("结束")
    }

    private static func state(_ app: AppState) -> String {
        let player = app.player
        let ready = PlayerLayerView.current?.playerLayer.isReadyForDisplay
        var parts = [
            "界面=\(app.project == nil ? "欢迎" : app.workspace.title)",
            "工程=\(app.project?.title ?? "无")",
            "有影片=\(app.hasVideo)",
            "画面就绪=\(ready.map(String.init) ?? "无画面")",
            "片段=\(app.layout.segments.count)",
            "可标记=\(app.workable.count)",
            "场=\(app.layout.scenes.filter(\.isReal).count)",
            String(format: "时间=%.4f", player.time),
            String(format: "播放器=%.6f", player.player.currentTime().seconds),
            String(format: "帧起点=%.6f", player.shownFrameStart()),
            "帧=\(Timecode.frames(player.shownFrameStart(), fps: player.fps))",
            "前后帧=\(app.stripShown)",
            "举刀=\(app.knife == nil ? "无" : (app.knifeFacing == .left ? "朝左" : "朝右"))",
            String(format: "范围=%.4f–%.4f", player.rangeStart, player.rangeEnd),
            "播放中=\(player.isPlaying)",
            "当前=\(app.currentInfo.map { app.layout.fullName(of: $0) } ?? "无")",
            "选中=\(app.selection.count)",
            "同步=\(app.sync.label)",
            "方式=\(app.mode.map { $0 == .local ? "本地" : "联网" } ?? "没选")",
            "外部命令=\(Command.runCount)",
        ]
        if let sheet = app.sheet { parts.append("面板=\(sheet.rawValue)") }
        if let remote = app.sync.remote { parts.append("远程=\((remote as NSString).lastPathComponent)") }
        if let desc = app.currentInfo?.seg.desc, !desc.isEmpty { parts.append("描述=\(desc)") }
        if let seg = app.currentInfo?.seg {
            let filled = Aspect.allCases.filter { !seg[keyPath: $0.path].isEmpty }
            if !filled.isEmpty {
                parts.append("四栏=" + filled.map { "\($0.title):\(seg[keyPath: $0.path])" }.joined(separator: "｜"))
            }
        }
        if let armed = app.armed { parts.append("箭头亮=\(armed.title)") }
        if let fingerprint = app.project?.video.fingerprint { parts.append("指纹=\(fingerprint.prefix(14))") }
        if app.project?.video.fullHash != nil { parts.append("全量校验=有") }
        if let banner = app.banner { parts.append("提示=\(banner.text)") }
        if let alert = app.alert { parts.append("警告=\(alert.title)｜\(alert.message.replacingOccurrences(of: "\n", with: " "))") }
        if let busy = app.busy { parts.append("忙=\(busy)") }
        return parts.joined(separator: "  ")
    }

    private static func zorder(_ app: AppState) -> String {
        guard let stage = PlayerLayerView.current, stage.window != nil else { return "层次：没有画面" }
        func chain(_ view: NSView) -> [NSView] {
            var out: [NSView] = []
            var current: NSView? = view
            while let v = current {
                out.insert(v, at: 0)
                current = v.superview
            }
            return out
        }
        let strips = ZoneView.all.filter {
            $0.window === stage.window && !$0.isHiddenOrHasHiddenAncestor && abs($0.bounds.height - FrameStrip.height(app)) < 1
        }
        guard let strip = strips.first else { return "层次：前后帧那一排没亮着" }
        let a = chain(stage), b = chain(strip)
        var i = 0
        while i < a.count, i < b.count, a[i] === b[i] { i += 1 }
        guard i > 0, i < a.count, i < b.count else { return "层次：比不了" }
        let siblings = a[i - 1].subviews
        let ia = siblings.firstIndex { $0 === a[i] } ?? -1, ib = siblings.firstIndex { $0 === b[i] } ?? -1
        let stripFrame = strip.convert(strip.bounds, to: nil), stageFrame = stage.convert(stage.bounds, to: nil)
        return "层次：视频排第 \(ia)，前后帧排第 \(ib)（共 \(siblings.count) 个）→ "
            + (ib > ia ? "前后帧压在视频上面" : "视频压在前后帧上面！")
            + String(format: "　重叠高度 %.0f", stripFrame.intersection(stageFrame).height)
    }

    /// 把窗口画成一张图。影片画面是另一层，这里用同一时间的那一帧补上。
    private static func snap(_ path: String, _ app: AppState) -> String {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) && $0.sheetParent == nil })
        else { return "没有窗口" }
        let target = (window.attachedSheet ?? window).contentView!
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return "拍不了" }
        target.cacheDisplay(in: target.bounds, to: rep)

        let size = target.bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let shot = rep.cgImage else { return "拍不了" }
        context.draw(shot, in: CGRect(origin: .zero, size: size))

        var videoNote = ""
        if window.attachedSheet == nil, let stage = PlayerLayerView.current, stage.window === window,
           let asset = app.player.asset, app.hasVideo {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            generator.maximumSize = CGSize(width: 1280, height: 720)
            let time = CMTime(seconds: app.player.time, preferredTimescale: 600_000)
            if let frame = try? generator.copyCGImage(at: time, actualTime: nil) {
                let rect = stage.convert(stage.bounds, to: target)
                let y = target.isFlipped ? size.height - rect.maxY : rect.minY
                let box = CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height)
                let fitted = AVMakeRect(aspectRatio: CGSize(width: frame.width, height: frame.height), insideRect: box)
                context.saveGState()
                if app.stripShown {
                    // 前后帧那一排盖在画面的下沿上：补画面时别把它盖回去
                    let stripTop = 30 + FrameStrip.height(app)
                    context.clip(to: CGRect(x: 0, y: stripTop, width: size.width, height: size.height - stripTop))
                }
                context.draw(frame, in: fitted)
                context.restoreGState()
                videoNote = String(format: " 画面区=%.0fx%.0f", rect.width, rect.height)
            }
        }
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { return "存不了" }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            return "已拍：\(path) \(Int(size.width))x\(Int(size.height))\(videoNote)"
        } catch {
            return "存不了：\(error.localizedDescription)"
        }
    }
}
