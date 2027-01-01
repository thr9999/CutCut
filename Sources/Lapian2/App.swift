import AppKit
import LapianCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct LapianApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("CutCut", id: "main") {
            RootView(app: delegate.app)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1380, height: 860)
        .commands { AppCommands(app: delegate.app) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let app = AppState()
    private var quitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        Input.install(app)
        Task {
            await app.start()
            await DebugScript.runIfAny(app)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        Task { await app.openAny(url) }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        app.sync.activated()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// 退出前：存盘、记住看到哪、把没上传的同步上去。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 开着的面板和提示先收起来
        app.sheet = nil
        app.alert = nil
        app.saveForQuit()
        if quitting || app.sync.remote == nil || app.sync.status == .idle { return .terminateNow }
        quitting = true
        app.busy = L("正在同步，马上退出…", "Syncing, then quitting…")
        Task {
            await app.sync.syncBeforeQuit()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// 菜单栏。界面上不放按钮，所有操作在这里都找得到。
struct AppCommands: Commands {
    let app: AppState

    var body: some Commands {
        let _ = app.english        // 换语言时菜单跟着换
        let local = app.mode == .local
        CommandGroup(replacing: .appSettings) {
            Button(L("使用方式…", "Local or Online…")) { app.sheet = .mode }
        }
        CommandGroup(replacing: .newItem) {
            Button(L("打开工作目录…", "Open Work Folder…")) { app.pickFolder() }.keyboardShortcut("o")
            Button(L("最近的工作目录…", "Recent Work Folders…")) { app.sheet = .library }.keyboardShortcut("l")
            Divider()
            Button(L("导出表格…", "Export Shot List…")) { app.pickExport() }.keyboardShortcut("e")
            Button(L("导出工作文件…", "Export Work File…")) { app.pickExportWork() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button(L("导入工作文件…", "Import Work File…")) { app.pickImportWork() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button(L("在访达中显示工作目录", "Show Work Folder in Finder")) { app.revealProject() }
            Divider()
            Button(L("更换片源…", "Replace Video…")) { app.confirmReplaceSource() }
            Button(L("关闭这部片子", "Close This Film")) { app.closeProject() }
        }
        CommandGroup(replacing: .saveItem) {
            Button(local ? L("存盘", "Save") : L("立即同步", "Sync Now")) { Task { await app.syncCommand() } }.keyboardShortcut("s")
            Button(local ? L("本地使用…", "Local Use…") : L("同步情况…", "Sync Status…")) { app.sheet = .sync }
        }
        CommandGroup(replacing: .undoRedo) {
            Button(L("撤销", "Undo")) { app.undoCommand() }.keyboardShortcut("z")
            Button(L("重做", "Redo")) { app.redoCommand() }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandMenu(L("界面", "View")) {
            Button(L("拆分　　1", "Split　　1")) { app.workspace = .split }.keyboardShortcut("1")
            Button(L("标记　　2", "Annotate　　2")) { app.workspace = .annotate }.keyboardShortcut("2")
            Button(L("分场　　3", "Scenes　　3")) { app.workspace = .scenes }.keyboardShortcut("3")
            Divider()
            Button(L("进度条看短一档　　=", "Timeline: Zoom In　　=")) { app.changeZoom(1) }
            Button(L("进度条看长一档　　-", "Timeline: Zoom Out　　-")) { app.changeZoom(-1) }
            Divider()
            Button(app.reverseScrub ? L("触控板滑动方向：换回来", "Trackpad Swipe Direction: Back to Normal")
                                    : L("触控板滑动方向：反过来", "Trackpad Swipe Direction: Reverse")) {
                app.reverseScrub.toggle()
                app.show(app.reverseScrub ? L("现在手指往左滑是往后走", "Swiping left now moves forward")
                                          : L("现在手指往右滑是往后走", "Swiping right now moves forward"))
            }
            Divider()
            // 换语言：这一项总是写着另一种语言的名字
            Button(app.english ? "中文界面" : "English Interface") { app.english.toggle() }
        }
        CommandMenu(L("片段", "Segment")) {
            Button(L("播放 / 暂停　　空格", "Play / Pause　　Space")) { app.player.togglePlay() }
            Menu(L("播放速度", "Speed")) {
                Button(L("0.5 倍", "0.5×")) { app.player.rate = 0.5 }
                Button(L("正常", "Normal")) { app.player.rate = 1 }
                Button(L("1.5 倍", "1.5×")) { app.player.rate = 1.5 }
                Button(L("2 倍", "2×")) { app.player.rate = 2 }
            }
            Button(L("循环播放 开 / 关　　L", "Loop On / Off　　L")) { app.player.loop.toggle() }
            Divider()
            Button(L("落一刀（朝向和前一刀相反）　　C", "Cut (opposite of the previous cut)　　C")) { app.cutHere() }
            Button(L("落一刀朝左的 ]（这一帧是最后一帧）　　按住 C 按 ←", "Cut ] (this frame is the last)　　hold C, ←")) {
                app.cutHere(facing: .left)
            }
            Button(L("落一刀朝右的 [（这一帧是第一帧）　　按住 C 按 →", "Cut [ (this frame is the first)　　hold C, →")) {
                app.cutHere(facing: .right)
            }
            Button(L("去掉前一刀　　⌫", "Remove the Previous Cut　　⌫")) { app.removeLastKnife() }
            Divider()
            Button(L("和上一个片段合并", "Merge with Previous Segment")) { app.mergeWithPrevious() }
            Button(L("和下一个片段合并", "Merge with Next Segment")) { app.mergeWithNext() }
            Divider()
            Button(L("把起点挪到这一帧　　[", "Move Start to This Frame　　[")) { app.trimStartHere() }
            Button(L("把终点挪到这一帧　　]", "Move End to This Frame　　]")) { app.trimEndHere() }
            Divider()
            Button(L("加一个镜头内标记　　M", "Add a Marker　　M")) { app.addMark() }
        }
        CommandMenu(L("分场", "Scenes")) {
            Button(L("把选中的镜头归成一场　　G", "Group Selected Shots into a Scene　　G")) { app.groupSelection() }
                .keyboardShortcut("g")
            Button(L("取消这一场", "Dissolve This Scene")) { app.ungroupScene() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Button(L("新的一场从选中的镜头开始 / 取消　　S", "Start a Scene at the Selected Shot / Undo　　S")) {
                app.startSceneAtSelection()
            }
            Divider()
            Button(L("新的一幕从这一场开始 / 取消　　A", "Start an Act at This Scene / Undo　　A")) { app.toggleAct() }
        }
        CommandGroup(replacing: .help) {
            Button(L("全部快捷键", "All Shortcuts")) { app.sheet = .shortcuts }.keyboardShortcut("/")
        }
    }
}

// MARK: - 需要弹系统面板的操作

extension AppState {
    /// 选一个工作目录。选影片文件也行：它所在的文件夹就是工作目录。
    func pickFolder() {
        let panel = NSOpenPanel()
        panel.title = L("选工作目录：放着一部片子的文件夹", "Choose a work folder: the folder holding one film")
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.folder, .movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task { await openAny(url) }
        }
    }

    func pickExport() {
        guard let project else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = L("\(project.title) 镜头表.csv", "\(project.title) shot list.csv")
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url {
            exportCSV(to: url)
        }
    }

    /// 工作文件在面板里的类型：扩展名是 cutcut。
    private static var workFileType: UTType { UTType(filenameExtension: WorkFile.ext) ?? .json }

    func pickExportWork() {
        guard let project else {
            show(L("先打开一个工作目录", "Open a work folder first"))
            return
        }
        let panel = NSSavePanel()
        panel.title = L("导出工作文件", "Export Work File")
        panel.nameFieldStringValue = "\(ProjectLibrary.safeFolderName(project.title)).\(WorkFile.ext)"
        panel.allowedContentTypes = [AppState.workFileType]
        if panel.runModal() == .OK, let url = panel.url {
            exportWork(to: url)
        }
    }

    func pickImportWork() {
        guard project != nil else {
            show(L("先打开这部片子的工作目录", "Open this film's work folder first"))
            return
        }
        let panel = NSOpenPanel()
        panel.title = L("导入工作文件：用它覆盖现在的内容", "Import a work file: it overwrites what is here")
        panel.allowedContentTypes = [AppState.workFileType, .json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task { await importWork(from: url) }
        }
    }

    func revealProject() {
        if let folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }

    /// 严格模式下唯一的出口：原片真的找不回来时，手动换片源。
    func confirmReplaceSource() {
        guard let project else { return }
        alert = AlertInfo(
            title: L("更换《\(project.title)》的片源？", "Replace the video of “\(project.title)”?"),
            message: L("切点和标记都是按原来那个影片的时间记的。新影片只要剪辑版本、片头长度有一点不同，它们就会全部错位。\n\n更换前会自动备份现在的工程。",
                       "Cuts and notes are timed against the original video. If the new one differs even slightly — another edit, a longer opening — all of them will be off.\n\nThe project is backed up automatically before replacing."),
            primary: L("取消", "Cancel"),
            secondary: L("选择新的影片…", "Choose the New Video…"),
            secondaryAction: { [weak self] in
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
                if panel.runModal() == .OK, let url = panel.url {
                    Task { await self?.replaceSource(with: url) }
                }
            })
    }

    func syncCommand() async {
        saveNow()
        if mode == .local {
            // 本地使用：没有同步，⌘S 就是存盘（平时改了也会自己存）
            if project != nil { show(L("已存盘", "Saved")) }
        } else if sync.remote == nil {
            // 没有开着的工作目录
            sheet = .sync
        } else {
            await sync.syncNow()
            if case .idle = sync.status { show(L("已同步", "Synced")) }
        }
    }

    /// 正在输入框里打字时，撤销的是打字；否则撤销的是切点和标记。
    func undoCommand() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.undoManager?.canUndo == true {
            editor.undoManager?.undo()
        } else {
            undo()
        }
    }

    func redoCommand() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.undoManager?.canRedo == true {
            editor.undoManager?.redo()
        } else {
            redo()
        }
    }
}
