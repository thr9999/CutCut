import AppKit
import LapianCore
import SwiftUI

/// 面板共用的外框。
private struct SheetFrame<Content: View>: View {
    let app: AppState
    let title: String
    let width: CGFloat
    var close = L("完成", "Done")
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button(close) { app.sheet = nil }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)
            content
        }
        .frame(width: width)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
    }
}

// MARK: - 使用方式

/// 这台电脑怎么用 CutCut：本地使用，还是联网同步。第一次打开时选一次（没选之前关不掉），以后在菜单里能改。
struct ModeSheet: View {
    @Bindable var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(L("怎么用 CutCut", "How to Use CutCut")).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                LanguageSwitch(app: app)
                if app.mode != nil {
                    Button(L("完成", "Done")) { app.sheet = nil }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 16)
            HStack(alignment: .top, spacing: 12) {
                card(.local, icon: Glyph.local, title: L("本地使用", "Local"),
                     text: L("不联网，也不用装别的东西。工程存在工作目录里。\n换电脑、交给别人：导出一个工作文件带过去，在那边导入。",
                             "Nothing goes online, nothing else to install. The project lives in the work folder.\nAnother Mac, another person: export a work file and import it there."))
                card(.online, icon: Glyph.online, title: L("联网同步", "Online Sync"),
                     text: L("几台电脑之间自动同步。\n一部片子一个 GitHub 仓库，这台电脑要有 git。",
                             "Syncs between your Macs on its own.\nOne GitHub repository per film; this Mac needs git."))
            }
            .padding(.horizontal, 22)
            Text(L("以后可以改：菜单「CutCut → 使用方式…」。", "You can change this later: menu CutCut → Local or Online…"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.faint)
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 20)
        }
        .frame(width: 580)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
    }

    private func card(_ mode: UseMode, icon: String, title: String, text: String) -> some View {
        ModeCard(on: app.mode == mode, icon: icon, title: title, text: text)
            .onTapGesture { Task { await app.chooseMode(mode) } }
            .background(Zone(kind: .mark, tag: mode == .local ? "方式 本地" : "方式 联网"))
    }
}

private struct ModeCard: View {
    let on: Bool
    let icon: String
    let title: String
    let text: String
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(on ? Theme.accent : Theme.text)
                    .frame(height: 26)
                Spacer()
                if on {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(Theme.accent)
                }
            }
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        .background(Color.white.opacity(hovering ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: on ? 1.5 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { hovering = $0 }
    }
}

// MARK: - 最近的工作目录

struct LibrarySheet: View {
    let app: AppState

    var body: some View {
        SheetFrame(app: app, title: L("工作目录", "Work Folders"), width: 540) {
            ScrollView {
                VStack(spacing: 2) {
                    if app.entries.isEmpty {
                        Text(L("还没有工作目录。把放着影片的文件夹拖进窗口，或者按 ⌘O。",
                               "No work folders yet. Drop a folder holding a video into the window, or press ⌘O."))
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.dim)
                            .padding(.vertical, 40)
                    }
                    ForEach(app.entries) { entry in
                        ProjectRow(entry: entry, current: entry.id == app.project?.id)
                            .onTapGesture {
                                app.sheet = nil
                                Task { await app.openFolder(entry.folder) }
                            }
                            .contextMenu {
                                Button(L("在访达中显示", "Show in Finder")) {
                                    NSWorkspace.shared.activateFileViewerSelecting([entry.folder])
                                }
                                Button(L("从列表里去掉", "Remove from List")) { app.forgetEntry(entry) }
                            }
                    }
                    ForEach(app.unreadable, id: \.self) { name in
                        Text(L("「\(name)」读不出来：可能是更新版本的 CutCut 存的，或者文件坏了。", "“\(name)” can't be read: saved by a newer version of CutCut, or the file is damaged."))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.warn)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 340)
            HStack(spacing: 10) {
                Text(L("一部片子一个文件夹。右键可以从列表里去掉，文件夹本身不会动。",
                       "One film, one folder. Right-click to remove one from the list; the folder itself is not touched."))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
                Spacer()
                Button(L("打开文件夹…", "Open Folder…")) {
                    app.sheet = nil
                    app.pickFolder()
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
    }
}

// MARK: - 建立项目

/// 在一个文件夹里建立项目。三样都齐了才能建：影片、git、远程仓库。缺哪样，哪一行就是红的，写着缺什么。
/// 本地使用时只看影片这一样。
struct SetupSheet: View {
    let app: AppState
    @State private var copied = false

    private var address: Binding<String> {
        Binding(get: { app.setup?.address ?? "" }, set: {
            // 改了地址：上一次没连上的说明就不作数了
            if app.setup?.address != $0 { app.setup?.problem = nil }
            app.setup?.address = $0
        })
    }

    var body: some View {
        SheetFrame(app: app, title: L("建立项目", "Set Up Project"), width: 580, close: L("取消", "Cancel")) {
            VStack(alignment: .leading, spacing: 14) {
                if let info = app.setup {
                    let working = info.working
                    let local = info.mode == .local
                    let problems = WorkDir.problems(info.look, gitInstalled: info.gitInstalled, remote: info.address, mode: info.mode)
                    Text(info.look.folder.path)
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    VStack(alignment: .leading, spacing: 12) {
                        videoRow(info, problems)
                        if local {
                            localRow()
                        } else {
                            gitRow(info, problems)
                            remoteRow(info, problems)
                        }
                    }
                    if let key = info.key { keyStep(key, page: info.keyPage) }
                    HStack(spacing: 10) {
                        Button(L("重新检查", "Check Again")) { Task { await app.refreshSetup() } }
                            .disabled(working)
                        Spacer()
                        if working {
                            ProgressView().controlSize(.small)
                            Text(local ? L("正在核对影片…", "Checking the video…") : L("正在连接远程仓库…", "Connecting to the remote repository…"))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.dim)
                        }
                        Button(L("建立", "Set Up")) { Task { await app.runSetup() } }
                            .keyboardShortcut(.defaultAction)
                            .disabled(working || !problems.isEmpty)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // 去访达把影片放进文件夹再回来：自己重新看一眼
            Task { await app.refreshSetup() }
        }
    }

    /// 一行检查：对勾或者叉，名字，一句话。
    private func row<Extra: View>(ok: Bool?, title: String, detail: String, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok == true ? "checkmark.circle.fill" : (ok == false ? "xmark.circle.fill" : "circle"))
                .font(.system(size: 15))
                .foregroundStyle(ok == true ? Color(red: 0.35, green: 0.8, blue: 0.5) : (ok == false ? Theme.warn : Theme.faint))
                .frame(width: 18)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                extra()
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(ok == false ? Theme.warn : Theme.dim)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
    }

    private func videoRow(_ info: SetupInfo, _ problems: [WorkDir.Problem]) -> some View {
        // 没建成是因为影片打不开：原因写在这一行（本地使用时只有这一行，什么原因都写在这里）
        let failed = info.videoProblem || info.mode == .local ? info.problem : nil
        let bad = problems.first { $0.area == .video }
        var detail = failed ?? bad?.text ?? (info.look.videos.first?.lastPathComponent ?? "")
        if bad == nil, failed == nil, info.look.hasProject {
            detail += L("　　文件夹里已经有工程，会沿用它", "　　The folder already has a project; it will be kept")
        }
        return row(ok: bad == nil && failed == nil, title: L("影片", "Video"), detail: detail) { EmptyView() }
            .background(Zone(kind: .mark, tag: "建立 影片"))
    }

    /// 本地使用：没有要检查的，只说明一句。
    private func localRow() -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: Glyph.local)
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
                .frame(width: 18)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 5) {
                Text(L("本地使用", "Local"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(L("不联网。工程存在这个文件夹里的「\(ProjectLibrary.fileName)」。",
                       "Nothing goes online. The project is kept in “\(ProjectLibrary.fileName)” inside this folder."))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func gitRow(_ info: SetupInfo, _ problems: [WorkDir.Problem]) -> some View {
        let bad = problems.first { $0.area == .git }
        return row(ok: bad == nil, title: "git", detail: bad?.text ?? L("这台电脑有 git 环境", "git is available on this Mac")) { EmptyView() }
    }

    private func remoteRow(_ info: SetupInfo, _ problems: [WorkDir.Problem]) -> some View {
        let working = info.working
        // 点了「建立」没连上、没传上去：原因写在这一行
        let failed = info.videoProblem ? nil : info.problem
        let bad = problems.first { $0.area == .remote }
        // 钥匙还没加：地址没问题，差的是下面那一步
        let needsKey = info.key != nil && failed == nil && bad == nil
        let detail = failed ?? bad?.text
            ?? (needsKey ? L("GitHub 还不认识这台电脑：照下面做一次。", "GitHub doesn't know this Mac yet: do the step below once.") : nil)
            ?? L("一部片子一个仓库。点「建立」时连接它：只上传工程（切点、标记、分场），影片不上传。",
                 "One film, one repository. Set Up connects to it: only the project (cuts, notes, scenes) is uploaded, never the video.")
        return row(ok: bad == nil && failed == nil && !needsKey ? nil : false, title: L("远程仓库", "Remote repository"), detail: detail) {
            TextField(L("https://github.com/用户名/仓库名", "https://github.com/user/repo"), text: address)
                .textFieldStyle(.plain)
                .font(Theme.mono(12))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 7))
                .onSubmit { Task { await app.runSetup() } }
                .disabled(working)
        }
    }

    private func keyStep(_ key: String, page keyPage: URL?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("GitHub 还不认识这台电脑。把下面这把钥匙加到你的 GitHub 账号里：只用做一次，以后每部片子的仓库都能用。",
                   "GitHub doesn't know this Mac yet. Add the key below to your GitHub account — once, and it works for every film's repository."))
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Text(key)
                .font(Theme.mono(10))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .lineLimit(3)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 7))
            Text(L("1　点「拷贝钥匙」。\n2　点「打开 GitHub 页面」：Title 随便填，Key 里粘贴，点 Add SSH key。\n3　回到这里再点「建立」。",
                   "1　Click Copy Key.\n2　Click Open GitHub Page: type anything as Title, paste into Key, click Add SSH key.\n3　Come back here and click Set Up again."))
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(copied ? L("已拷贝", "Copied") : L("拷贝钥匙", "Copy Key")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(key, forType: .string)
                    copied = true
                }
                if let keyPage {
                    Button(L("打开 GitHub 页面", "Open GitHub Page")) { NSWorkspace.shared.open(keyPage) }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 同步

/// 开着的工作目录和它的远程仓库：连的是哪个，现在什么状态。
struct SyncSheet: View {
    let app: AppState
    @State private var copied = false

    var body: some View {
        SheetFrame(app: app, title: app.mode == .local ? L("本地使用", "Local") : L("同步", "Sync"), width: 560) {
            VStack(alignment: .leading, spacing: 14) {
                if app.mode == .local {
                    body(L("不联网，不同步。工程存在工作目录里的「\(ProjectLibrary.fileName)」，改了自动存。",
                           "Nothing goes online and nothing syncs. The project is kept in “\(ProjectLibrary.fileName)” in the work folder and saves on its own."))
                    body(L("换电脑、交给别人：在这边导出一个工作文件，带过去，在那边导入。导入是覆盖：那边的内容整个换成工作文件里的（会先留一份备份，也可以按 ⌘Z 撤回）。两边要用同一个影片文件。",
                           "Another Mac, another person: export a work file here, carry it over, import it there. Importing overwrites — what is there is replaced entirely by the work file (a backup is kept first, and ⌘Z takes it back). Both sides need the very same video file."))
                    HStack(spacing: 10) {
                        Button(L("导出工作文件…", "Export Work File…")) {
                            app.sheet = nil
                            app.pickExportWork()
                        }
                        .disabled(app.project == nil)
                        Button(L("导入工作文件…", "Import Work File…")) {
                            app.sheet = nil
                            app.pickImportWork()
                        }
                        .disabled(app.project == nil)
                        Spacer()
                        Button(L("使用方式…", "Local or Online…")) { app.sheet = .mode }
                    }
                    if app.project == nil {
                        Text(L("先打开一个工作目录，才有东西可以导出、导入。", "Open a work folder first — then there is something to export or import."))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.faint)
                    }
                } else if let remote = app.sync.remote {
                    Text(remote)
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                    body(app.sync.detail)
                    body(L("只传工程（切点、标记、分场），不传影片。打开时先看远程仓库有没有新的提交，有就先同步下来；改完半分钟后、关掉片子和退出时自动上传。",
                           "Only the project (cuts, notes, scenes) is carried, never the video. On opening, the remote repository is checked for new commits and synced down first; edits upload half a minute later, and when you close the film or quit."))
                    HStack(spacing: 10) {
                        Button(app.sync.isRunning ? L("正在同步…", "Syncing…") : L("立即同步", "Sync Now")) {
                            Task { await app.sync.syncNow() }
                        }
                        .disabled(app.sync.isRunning)
                        Spacer()
                        if let key = app.sync.publicKey {
                            Button(copied ? L("已拷贝", "Copied") : L("拷贝这台电脑的钥匙", "Copy This Mac's Key")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(key, forType: .string)
                                copied = true
                            }
                        }
                        Button(L("使用方式…", "Local or Online…")) { app.sheet = .mode }
                    }
                } else {
                    body(L("打开一个工作目录以后，这里显示它和远程仓库的同步情况。",
                           "Open a work folder to see how it syncs with its remote repository."))
                    HStack {
                        Spacer()
                        Button(L("使用方式…", "Local or Online…")) { app.sheet = .mode }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
    }

    private func body(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.dim)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

// MARK: - 快捷键

struct ShortcutsSheet: View {
    let app: AppState

    private var groups: [(String, [(String, String)])] {
        Lang.english ? ShortcutsSheet.english : ShortcutsSheet.chinese
    }

    private static let chinese: [(String, [(String, String)])] = [
        ("刀的规矩", [
            ("[　朝右的刀", "落在这一帧前面：这一帧是后面那一段的第一帧"),
            ("]　朝左的刀", "落在这一帧后面：这一帧是前面那一段的最后一帧"),
            ("[ … ]", "左边朝右、右边朝左，闭合了，就是一个镜头"),
            ("[ 一帧 ]", "只框住一帧：独立帧，不算镜头"),
            ("] … [", "两刀都背对着的那一段是间隔（转场、黑场这些），不是镜头"),
            ("红色的刀", "还没配上另一把，它护着的那一段没闭合。看前后帧时它会轻轻地闪"),
            ("片头、片尾", "片头固定有一刀朝右，片尾固定有一刀朝左，去不掉"),
        ]),
        ("到处都能用", [
            ("空格", "播放 / 暂停（点一下画面也行）"),
            ("双指左右滑", "前后走 1 帧，每格震一下"),
            ("⌘ + 双指滑", "前后走 1 秒"),
            ("← → 或 , .", "前后走 1 帧（分场里 ← → 是换镜头）"),
            ("⌘← ⌘→", "前后走 1 秒"),
            ("点进度条", "直接跳到那里"),
            ("1 2 3", "拆分 / 标记 / 分场"),
            ("Esc", "离开输入框，回到快捷键"),
            ("⌘Z ⇧⌘Z", "撤销 / 重做"),
            ("⌘S", "立即同步（本地使用时：存盘）"),
            ("⇧⌘E　⇧⌘I", "导出 / 导入工作文件：换电脑、交给别人时用。导入是覆盖，可以按 ⌘Z 撤回"),
            ("右上角 中 | EN", "界面换成中文 / 英文（菜单「界面」里也有）。工程里存的东西不变"),
        ]),
        ("① 拆分", [
            ("C", "落一刀。朝向和前一刀相反：前一刀朝右 [，这一刀就朝左 ]"),
            ("按住 C，再按 ← →", "自己选这一刀朝左 ] 还是朝右 [，松开 C 落刀；按 Esc 收刀不切"),
            ("按住 V", "底下排出当前帧和它前后的帧，有刀的地方画着刀；← → 或双指滑一次走 1 帧，鼠标点哪一帧就跳到哪一帧；− ＝ 让帧小些（排得更多）或大些"),
            ("⌫", "去掉前一刀（这一帧上的，或者它前面最近的那一刀）"),
            ("鼠标停在刀上", "刀变红、冒出一个 ✕，点它去掉这一刀（进度条在 3 分钟档，或者按住 V 的时候）"),
            ("[ ]", "把当前片段的起点 / 终点挪到这一帧（这一帧算在片段里）"),
            ("↑ ↓", "上一个 / 下一个切点"),
            ("- = 或 双指捏合", "进度条换档：全片 / 3 分钟（点进度条右上角那两个字也行）。放大以后进度条只显示当前位置前后的一段；底下那条细线是整部片子，亮的一块就是现在看的这一段，点它可以跳到别处"),
        ]),
        ("② 标记", [
            ("↑ ↓", "上一个 / 下一个片段"),
            ("↩", "写描述；写完再按 ↩"),
            ("Q W E R", "景别 / 角度 / 运镜 / 进入方式，轮着换（加 ⇧ 往回）"),
            ("→　或 ⌥Q ⌥W ⌥E", "镜头里变了（全景→近景、固定→摇）：点行尾的 →，再点它变成了什么；按住 ⇧ 直接点词也一样。键盘是 ⌥Q ⌥W ⌥E 往后接一段，再用 Q W E 挑；加 ⇧ 退掉最后一段。先后顺序写在标题旁边，点其中一段去掉它"),
            ("∿", "说不清：归不进这些词的时候选它，细节写进备注"),
            ("T", "类型：镜头、转场、片头片尾、字幕或黑场（间隔不能是镜头）"),
            ("M", "在这一帧加一个镜头内标记"),
            ("C ⌫ [ ]　按住 V", "切点不对，在这里直接改（⌫ 在这里是和上一段合并）"),
            ("L", "循环播放 开 / 关"),
        ]),
        ("③ 分场", [
            ("← →", "上一个 / 下一个镜头"),
            ("⇧← ⇧→", "连着选（也可以按住 ⇧ 点）"),
            ("G", "把选中的镜头归成一场"),
            ("⇧⌘G", "取消这一场"),
            ("S", "新的一场从选中的镜头开始 / 取消"),
            ("↩", "写场名"),
            ("↑ ↓", "上一场 / 下一场"),
            ("A", "新的一幕从这一场开始 / 取消"),
        ]),
    ]

    private static let english: [(String, [(String, String)])] = [
        ("How cuts work", [
            ("[", "Sits before this frame: the frame is the first frame of what follows"),
            ("]", "Sits after this frame: the frame is the last frame of what came before"),
            ("[ … ]", "Opened by [ and closed by ] — that is one shot"),
            ("[ one frame ]", "Only one frame inside: a single frame, not a shot"),
            ("] … [", "The stretch between two cuts facing away from it is a gap (transition, black…), not a shot"),
            ("Red cut", "Not paired yet — the stretch it faces is still open. It pulses in the frame strip"),
            ("Head, tail", "The film always starts with a fixed [ and ends with a fixed ] — they can't be removed"),
        ]),
        ("Everywhere", [
            ("Space", "Play / pause (clicking the picture works too)"),
            ("Two-finger swipe", "Step 1 frame, with a tick per step"),
            ("⌘ + swipe", "Step 1 second"),
            ("← → or , .", "Step 1 frame (in Scenes ← → is previous / next shot)"),
            ("⌘← ⌘→", "Step 1 second"),
            ("Click the timeline", "Jump straight there"),
            ("1 2 3", "Split / Annotate / Scenes"),
            ("Esc", "Leave the text field, back to shortcuts"),
            ("⌘Z ⇧⌘Z", "Undo / redo"),
            ("⌘S", "Sync now (local use: save)"),
            ("⇧⌘E　⇧⌘I", "Export / import a work file — for another Mac or another person. Importing overwrites; ⌘Z takes it back"),
            ("中 | EN, top right", "Chinese / English interface (also in the View menu). What is stored in the project doesn't change"),
        ]),
        ("① Split", [
            ("C", "Cut. It faces the opposite way of the previous cut: after a [, this one is a ]"),
            ("Hold C, then ← →", "Choose ] or [ yourself, release C to cut; Esc cancels without cutting"),
            ("Hold V", "Shows this frame and the frames around it, with the cuts drawn in. ← → or a swipe steps 1 frame, a click jumps to that frame; − = makes the frames smaller (more of them) or larger"),
            ("⌫", "Remove the previous cut (the one on this frame, or the nearest one before it)"),
            ("Hover a cut", "It turns red and shows a ✕ — click it to remove that cut (3 min timeline, or while holding V)"),
            ("[ ]", "Move the start / end of the current segment to this frame (the frame stays inside)"),
            ("↑ ↓", "Previous / next cut"),
            ("- = or pinch", "Timeline zoom: all / 3 min (or click the two labels at the top right of the timeline). Zoomed in, the timeline shows only the stretch around the playhead; the thin line below is the whole film, the bright block is what you are looking at — click it to jump elsewhere"),
        ]),
        ("② Annotate", [
            ("↑ ↓", "Previous / next segment"),
            ("↩", "Write the description; press ↩ again when done"),
            ("Q W E R", "Size / angle / movement / transition — cycle through (⇧ to go back)"),
            ("→　or ⌥Q ⌥W ⌥E", "It changes within the shot (FS→MCU, static→pan): click the → at the end of the row, then what it becomes; ⇧-clicking a word does the same. On the keyboard ⌥Q ⌥W ⌥E adds a stage, Q W E picks it; add ⇧ to drop the last stage. The order is written next to the title — click a stage to remove it"),
            ("∿", "Can't be put into these words — pick this and explain in the notes"),
            ("T", "Type: shot, transition, titles, text or black (a gap can't be a shot)"),
            ("M", "Add a marker on this frame"),
            ("C ⌫ [ ]　hold V", "Fix a wrong cut right here (⌫ here merges with the previous segment)"),
            ("L", "Loop on / off"),
        ]),
        ("③ Scenes", [
            ("← →", "Previous / next shot"),
            ("⇧← ⇧→", "Extend the selection (or ⇧-click)"),
            ("G", "Group the selected shots into a scene"),
            ("⇧⌘G", "Dissolve this scene"),
            ("S", "Start a scene at the selected shot / undo"),
            ("↩", "Write the scene title"),
            ("↑ ↓", "Previous / next scene"),
            ("A", "Start an act at this scene / undo"),
        ]),
    ]

    var body: some View {
        SheetFrame(app: app, title: L("快捷键", "Shortcuts"), width: 620) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(groups, id: \.0) { group in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(group.0)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                            ForEach(group.1, id: \.0) { row in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(row.0)
                                        .font(.system(size: 12, weight: .medium, design: .rounded))
                                        .foregroundStyle(Theme.text)
                                        .frame(width: 168, alignment: .leading)
                                    Text(row.1)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.dim)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 500)
        }
    }
}
