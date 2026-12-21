import Foundation
import LapianCore
import Observation

/// 界面这一侧的同步：什么时候同步、现在什么状态。真正干活的是 LapianCore 的 SyncEngine。
/// 同步跟着开着的工作目录走：一部片子一个文件夹、一个远程仓库。
@MainActor @Observable
final class SyncModel {
    enum Status: Equatable {
        case notSet            // 没有开着的工作目录
        case idle              // 都同步好了
        case pending           // 有改动等着上传
        case syncing
        case offline(String)   // 连不上，改动先留在本机
        case failed(String)
    }

    /// 试着连一个远程仓库的结果。
    enum Probe {
        case ok(String)                                              // 连得上，用这个地址
        case needsKey(publicKey: String, page: URL?, reason: String) // GitHub 还不认识这台电脑
        case failed(String)
    }

    private(set) var status: Status = .notSet
    private(set) var remote: String?
    private(set) var lastSynced: Date?
    private(set) var isRunning = false

    @ObservationIgnored private unowned let app: AppState
    @ObservationIgnored private var engine: SyncEngine?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let queue = DispatchQueue(label: "lapian.sync", qos: .utility)

    init(app: AppState) {
        self.app = app
    }

    private static func makeEngine(_ folder: URL, deviceName: String) -> SyncEngine {
        let engine = SyncEngine(root: folder, deviceName: deviceName)
        engine.keyURL = AppPaths.keyFile
        engine.knownHostsURL = AppPaths.knownHosts
        engine.backupDir = AppPaths.backups
        engine.ignoreRules = WorkDir.ignoreRules
        return engine
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    /// 界面上显示的一句话状态。
    var label: String {
        switch status {
        case .notSet: return L("未同步", "Not synced")
        case .idle: return L("已同步", "Synced")
        case .pending: return L("待上传", "To upload")
        case .syncing: return L("同步中", "Syncing")
        case .offline: return L("离线", "Offline")
        case .failed: return L("同步出错", "Sync error")
        }
    }

    var detail: String {
        switch status {
        case .notSet: return L("没有开着的工作目录。", "No work folder is open.")
        case .idle:
            guard let lastSynced else { return L("这台电脑和远程仓库的内容一致。", "This Mac and the remote repository are identical.") }
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            let when = formatter.string(from: lastSynced)
            return L("这台电脑和远程仓库的内容一致（\(when) 同步过）。", "This Mac and the remote repository are identical (synced at \(when)).")
        case .pending:
            return L("有改动还没上传，过一会儿会自动上传，也可以按 ⌘S 立即同步。",
                     "Some changes aren't uploaded yet. They upload on their own shortly, or press ⌘S to sync now.")
        case .syncing: return L("正在同步…", "Syncing…")
        case .offline(let why):
            return L("现在连不上远程仓库，改动先存在这台电脑上，连上后会自动补传。\n（\(why)）",
                     "The remote repository can't be reached right now. Changes stay on this Mac and upload once it's back.\n(\(why))")
        case .failed(let why): return why
        }
    }

    // MARK: 跟着工作目录走

    /// 打开了一个工作目录：同步换到这个文件夹。
    func attach(_ folder: URL) async {
        timer?.cancel()
        engine = SyncModel.makeEngine(folder, deviceName: app.deviceName)
        lastSynced = nil
        await refresh()
    }

    /// 要离开现在的工作目录了：把没上传的传上去，然后松手。
    func detach() async {
        timer?.cancel()
        var waited = 0
        while isRunning, waited < 600 {
            try? await Task.sleep(for: .milliseconds(50))
            waited += 1
        }
        if remote != nil, status != .idle { _ = await syncNow() }
        timer?.cancel()
        engine = nil
        remote = nil
        lastSynced = nil
        status = .notSet
    }

    func refresh() async {
        guard let engine else {
            remote = nil
            status = .notSet
            return
        }
        let info = await run { () -> (String?, Bool) in
            guard engine.isRepo, Git.isInstalled() else { return (nil, false) }
            return (engine.remoteURL, engine.hasUnpushed)
        }
        guard self.engine === engine else { return }
        remote = info.0
        status = info.0 == nil ? .notSet : (info.1 ? .pending : .idle)
    }

    /// 取一次远程仓库，看它有没有新的提交。
    func check() async -> RemoteCheck {
        guard let engine else {
            return .offline(L("没有开着的工作目录", "No work folder is open"))
        }
        return await run { engine.checkRemote() }
    }

    /// 内容改了：过半分钟没有新改动就自动同步。
    func noteLocalChange() {
        guard remote != nil else { return }
        if status != .syncing { status = .pending }
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { await self?.syncNow() }
        }
    }

    /// 回到这个应用时，隔了一阵就顺手同步一次，拿别的电脑的改动。
    func activated() {
        guard remote != nil, !isRunning else { return }
        if let lastSynced, Date().timeIntervalSince(lastSynced) < 120 { return }
        Task { await syncNow() }
    }

    // MARK: 同步

    @discardableResult
    func syncNow() async -> SyncResult? {
        guard let engine, remote != nil, !isRunning else { return nil }
        isRunning = true
        timer?.cancel()
        app.saveNow(force: true)
        let baseline = app.project
        status = .syncing
        engine.deviceName = app.deviceName
        let message = app.commitMessage()
        let result = await run { engine.sync(message: message) }
        isRunning = false
        // 同步的这几秒里换了工作目录：这个结果是上一个文件夹的，和现在开着的没关系
        guard self.engine === engine else { return result }
        app.afterSync(result, baseline: baseline)
        switch result.state {
        case .synced:
            status = .idle
            lastSynced = Date()
        case .localOnly:
            status = .notSet
        case .offline(let why):
            status = .offline(why)
        case .failed(let why):
            status = .failed(why)
        }
        if app.dirty {
            // 同步的这几秒里又改了东西：存盘，稍后再同步一次
            app.scheduleSave()
            noteLocalChange()
        }
        return result
    }

    /// 退出前把没上传的传上去，最多等 20 秒。
    func syncBeforeQuit() async {
        guard remote != nil, status != .idle else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await self.syncNow() }
            group.addTask { try? await Task.sleep(for: .seconds(20)) }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: 建立工作目录

    /// 试着连一个远程仓库，什么都不改。
    /// 要的是「传得上去」的连法：这台电脑的钥匙 GitHub 认识，或者这台电脑存着 GitHub 的登录。
    /// 都没有，就把钥匙交给用户去加（公开的仓库不登录也读得到，光能读不算连上）。
    func probe(_ input: String) async -> Probe {
        let candidates = RemoteAddress.candidates(for: input)
        guard !candidates.isEmpty else { return .failed(WorkDir.Problem.badRemote.text) }
        let tester = SyncModel.makeEngine(FileManager.default.temporaryDirectory, deviceName: app.deviceName)
        let keyed = candidates.filter(\.needsKey)
        var reason = ""
        if SyncKey.publicKey(at: AppPaths.keyFile) != nil {
            for candidate in keyed {
                let output = await run { tester.test(url: candidate.url, useKey: true) }
                if output.ok { return .ok(candidate.url) }
                reason = output.message
            }
        }
        for candidate in candidates where !candidate.needsKey {
            if candidate.url.hasPrefix("https://") || candidate.url.hasPrefix("http://") {
                guard let host = URLComponents(string: candidate.url)?.host,
                      await run({ Git.hasStoredLogin(host: host) }) else { continue }
            }
            let output = await run { tester.test(url: candidate.url, useKey: false) }
            if output.ok { return .ok(candidate.url) }
            if reason.isEmpty { reason = output.message }
        }
        guard !keyed.isEmpty else {
            return .failed(SetupError.offline(reason.isEmpty ? L("找不到这个仓库", "The repository wasn't found") : reason)
                .localizedDescription)
        }
        do {
            let publicKey = try SyncKey.ensure(at: AppPaths.keyFile, comment: "cutcut-sync")
            return .needsKey(publicKey: publicKey, page: RemoteAddress.accountKeyPage(for: input), reason: reason)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 在这个文件夹里建立工作目录（建仓库、连远程、第一次同步）。没成的话文件夹恢复原样。
    func setUp(folder: URL, url: String, fresh: Project, video: VideoRef) async -> Result<SetupReport, Error> {
        let engine = SyncModel.makeEngine(folder, deviceName: app.deviceName)
        return await run { Result { try engine.setUp(remote: url, fresh: fresh, video: video) } }
    }

    var publicKey: String? { SyncKey.publicKey(at: AppPaths.keyFile) }
}

extension AppState {
    /// 同步让本机的文件变了：正开着的工程要跟上。
    func afterSync(_ result: SyncResult, baseline: Project?) {
        let changed = Set(result.report.changedPaths.map { $0.precomposedStringWithCanonicalMapping })
        if !changed.isEmpty {
            reloadEntries()
            if let folder, let current = project,
               changed.contains(ProjectLibrary.fileName.precomposedStringWithCanonicalMapping) {
                if let disk = try? library.load(folder: folder) {
                    if let baseline, current != baseline {
                        // 同步的这几秒里又改了东西：把这几秒的改动合进去
                        let merged = ProjectMerge.merge(base: baseline, ours: current, theirs: disk).project
                        replaceProject(merged, markDirty: true)
                    } else {
                        replaceProject(disk, markDirty: false)
                    }
                    show(L("另一台电脑的改动已经合进来了", "Changes from the other Mac were merged in"))
                } else if !FileManager.default.fileExists(atPath: library.fileURL(in: folder).path) {
                    let title = current.title
                    closeProject(discard: true)
                    alert = AlertInfo(title: L("《\(title)》的工程在另一台电脑上被删除了", "The project of “\(title)” was deleted on another Mac"),
                                      message: L("同步后这台电脑上也删掉了它。需要的话可以从远程仓库的历史里找回。",
                                                 "After syncing it was removed here too. If needed, it can be recovered from the history of the remote repository."))
                }
            }
        }
        if !result.report.notes.isEmpty {
            alert = AlertInfo(
                title: L("两台电脑改到了同一处", "Both Macs changed the same thing"),
                message: result.report.notes.joined(separator: "\n")
                    + L("\n\n合并前两边的原样各备份了一份，在：\n\(AppPaths.backups.path)",
                        "\n\nBoth versions were backed up before merging, at:\n\(AppPaths.backups.path)"))
        }
    }
}
