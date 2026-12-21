import Foundation

/// 一次同步做了什么。
public struct SyncReport: Equatable, Sendable {
    public var committed = false          // 本机有改动，已记入历史
    public var pushed = false             // 已上传
    public var pulled = false             // 已下载别的电脑的改动
    public var changedPaths: [String] = []  // 这次同步让本机哪些文件变了
    public var notes: [String] = []       // 合并时需要告诉用户的事
    public init() {}
}

public struct SyncResult: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case localOnly          // 还没设置同步，只记了本机历史
        case synced
        case offline(String)    // 连不上，本机改动留着下次再传
        case failed(String)
    }
    public var state: State
    public var report: SyncReport
}

/// 同步：工作目录本身是一个 git 仓库，远端是这部片子在 GitHub 上自己的仓库。
/// 每次同步 = 记下本机改动 → 取回远端 → 需要时合并 → 上传。
public final class SyncEngine: @unchecked Sendable {
    public let root: URL
    public var deviceName: String
    public var keyURL: URL?
    public var knownHostsURL: URL?
    public var backupDir: URL?
    /// 哪些东西不上传。工作目录用 WorkDir.ignoreRules：只上传工程文件，影片留在本机。
    public var ignoreRules = ".DS_Store\n"
    public let branch = "main"

    public init(root: URL, deviceName: String) {
        self.root = root
        self.deviceName = deviceName
    }

    // MARK: 基础

    private var sshCommand: String? {
        guard let keyURL, let knownHostsURL, FileManager.default.fileExists(atPath: keyURL.path) else { return nil }
        return SyncKey.sshCommand(keyURL: keyURL, knownHosts: knownHostsURL)
    }

    func git(_ args: [String], network: Bool = false) -> CommandOutput {
        var g = Git(cwd: root)
        g.config = [
            "-c", "core.quotepath=false",
            "-c", "user.name=\(deviceName)",
            "-c", "user.email=lapian@localhost",
            "-c", "commit.gpgsign=false",
            "-c", "core.hooksPath=/dev/null",
        ]
        g.env["GIT_ASKPASS"] = "/usr/bin/true"
        if network, let sshCommand { g.env["GIT_SSH_COMMAND"] = sshCommand }
        return g.run(args, timeout: network ? 45 : 60)
    }

    public var isRepo: Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path)
    }

    public func ensureRepo() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if !isRepo {
            var result = git(["init", "-b", branch])
            if !result.ok {
                result = git(["init"])
                _ = git(["symbolic-ref", "HEAD", "refs/heads/\(branch)"])
            }
            guard isRepo else {
                throw SyncError.git(L("没法在这个文件夹里建立仓库：\(result.message)",
                                      "Couldn't create a repository in this folder: \(result.message)"))
            }
        }
        // 工程文件两边都改过时不让 git 按行硬拼，交给我们按片段合并
        writeIfMissing(".gitattributes", "*.json -merge -text\n")
        writeIfMissing(".gitignore", ignoreRules)
    }

    private func writeIfMissing(_ name: String, _ content: String) {
        let url = root.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data(content.utf8).write(to: url)
        }
    }

    public var remoteURL: String? {
        guard isRepo else { return nil }
        let result = git(["remote", "get-url", "origin"])
        return result.ok && !result.trimmed.isEmpty ? result.trimmed : nil
    }

    public func setRemote(_ url: String?) throws {
        try ensureRepo()
        if let url {
            let result = remoteURL == nil ? git(["remote", "add", "origin", url])
                                          : git(["remote", "set-url", "origin", url])
            if !result.ok { throw SyncError.git(result.message) }
        } else if remoteURL != nil {
            _ = git(["remote", "remove", "origin"])
        }
    }

    /// 试一下这个地址连不连得上。
    public func test(url: String, useKey: Bool) -> CommandOutput {
        var g = Git(cwd: FileManager.default.temporaryDirectory)
        g.env["GIT_ASKPASS"] = "/usr/bin/true"
        if useKey, let sshCommand { g.env["GIT_SSH_COMMAND"] = sshCommand }
        return g.run(["ls-remote", "--heads", url], timeout: 30)
    }

    private func head() -> String? {
        let result = git(["rev-parse", "-q", "--verify", "HEAD^{commit}"])
        return result.ok && !result.trimmed.isEmpty ? result.trimmed : nil
    }

    /// 本机有没有还没上传的历史。
    public var hasUnpushed: Bool {
        guard isRepo, remoteURL != nil, head() != nil else { return false }
        let ref = "refs/remotes/origin/\(branch)"
        guard git(["rev-parse", "-q", "--verify", ref]).ok else { return true }
        return ((try? counts(ref))?.ahead ?? 0) > 0
    }

    /// 把片库里现在的样子记进本机历史。没有改动时返回 false。
    @discardableResult
    public func commitLocal(message: String) throws -> Bool {
        try ensureRepo()
        let add = git(["add", "-A"])
        if !add.ok { throw SyncError.git(add.message) }
        if git(["diff", "--cached", "--quiet"]).status == 0 { return false }
        let commit = git(["commit", "-q", "-m", message])
        if !commit.ok { throw SyncError.git(commit.message) }
        return true
    }

    private func counts(_ ref: String) throws -> (ahead: Int, behind: Int) {
        let result = git(["rev-list", "--left-right", "--count", "HEAD...\(ref)"])
        let parts = result.trimmed.split(whereSeparator: { $0 == "\t" || $0 == " " }).compactMap { Int($0) }
        guard result.ok, parts.count == 2 else { throw SyncError.git(result.message) }
        return (parts[0], parts[1])
    }

    private func changed(from old: String?, to new: String?) -> [String] {
        guard let new, old != new else { return [] }
        let result = old == nil ? git(["ls-tree", "-r", "--name-only", "-z", new])
                                : git(["diff", "--name-only", "-z", old!, new])
        return result.text.split(separator: "\0").map(String.init)
    }

    // MARK: 同步

    public func sync(message: String) -> SyncResult {
        var report = SyncReport()
        // 本机自己的改动记进历史之后的位置。从这里往后变了的文件，才是「同步带来的变化」
        var mine = isRepo ? head() : nil
        // 无论走到哪一步结束，都要告诉界面本机哪些文件被同步改过
        func finish(_ state: SyncResult.State) -> SyncResult {
            report.changedPaths = changed(from: mine, to: head())
            if mine == nil, !report.pulled { report.changedPaths = [] }
            return SyncResult(state: state, report: report)
        }

        do {
            report.committed = try commitLocal(message: message)
            mine = head()
            guard remoteURL != nil else { return finish(.localOnly) }
            let remoteRef = "refs/remotes/origin/\(branch)"
            var lastError = ""

            for _ in 0..<3 {
                let fetch = git(["fetch", "--prune", "origin"], network: true)
                if !fetch.ok { return finish(.offline(fetch.message)) }
                let hasRemote = git(["rev-parse", "-q", "--verify", remoteRef]).ok
                let hasLocal = head() != nil

                var needPush = false
                if !hasRemote {
                    if !hasLocal { return finish(.synced) }
                    needPush = true
                } else if !hasLocal {
                    // 这台电脑还什么都没有：直接用远端的
                    let reset = git(["reset", "--hard", remoteRef])
                    if !reset.ok { throw SyncError.git(reset.message) }
                    report.pulled = true
                } else {
                    let (ahead, behind) = try counts(remoteRef)
                    if behind > 0 {
                        if ahead == 0 {
                            let ff = git(["merge", "--ff-only", remoteRef])
                            if !ff.ok { throw SyncError.git(ff.message) }
                        } else {
                            try mergeRemote(remoteRef, report: &report)
                        }
                        report.pulled = true
                    }
                    needPush = ahead > 0
                }

                if !needPush { return finish(.synced) }
                let push = git(["push", "origin", "HEAD:refs/heads/\(branch)"], network: true)
                if push.ok {
                    report.pushed = true
                    return finish(.synced)
                }
                lastError = push.message
                // 只有「别的电脑抢先上传了」才值得重来；权限之类的问题重试也没用
                let raced = push.stderr.contains("rejected") || push.stderr.contains("fetch first")
                if !raced { break }
            }
            return finish(.failed(L("上传没有成功：\(lastError)", "Upload failed: \(lastError)")))
        } catch {
            return finish(.failed(error.localizedDescription))
        }
    }

    /// 两边都有新改动：合并。工程文件按片段合并，不会按行硬拼。
    private func mergeRemote(_ ref: String, report: inout SyncReport) throws {
        let related = git(["merge-base", "HEAD", ref]).ok
        var args = ["merge", "--no-ff", "--no-commit"]
        if !related { args.append("--allow-unrelated-histories") }
        args.append(ref)
        let merge = git(args)
        let merging = FileManager.default.fileExists(atPath: root.appendingPathComponent(".git/MERGE_HEAD").path)
        guard merging else {
            if merge.ok { return }
            throw SyncError.git(L("合并两台电脑的改动时出错：\(merge.message)",
                                  "Merging the changes from both Macs failed: \(merge.message)"))
        }
        do {
            let unmerged = git(["diff", "--name-only", "--diff-filter=U", "-z"]).text
                .split(separator: "\0").map(String.init)
            for path in unmerged { try resolve(path, report: &report) }
            let commit = git(["commit", "-q", "-m", "合并两台电脑的改动（\(deviceName)）"])
            if !commit.ok {
                throw SyncError.git(L("合并两台电脑的改动时出错：\(commit.message)",
                                      "Merging the changes from both Macs failed: \(commit.message)"))
            }
        } catch {
            _ = git(["merge", "--abort"])
            throw error
        }
    }

    private func stage(_ n: Int, _ path: String) -> Data? {
        let result = git(["show", ":\(n):\(path)"])
        return result.ok ? result.stdout : nil
    }

    private func resolve(_ path: String, report: inout SyncReport) throws {
        let base = stage(1, path), ours = stage(2, path), theirs = stage(3, path)
        var result: Data? = ours ?? theirs

        if (path as NSString).lastPathComponent == ProjectLibrary.fileName {
            // 工程文件就在工作目录最上面一层时，片名用文件夹的名字
            let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let name = parent.isEmpty ? root.lastPathComponent : parent
            let o = ours.flatMap { try? ProjectLibrary.decode($0) }
            let t = theirs.flatMap { try? ProjectLibrary.decode($0) }
            let b = base.flatMap { try? ProjectLibrary.decode($0) }
            if let o, let t {
                let merged = ProjectMerge.merge(base: b, ours: o, theirs: t)
                result = try ProjectLibrary.encode(merged.project)
                if !merged.notes.isEmpty {
                    report.notes += merged.notes.map { "《\(name)》\($0)" }
                    backup(name: name, ours: ours, theirs: theirs)
                }
            } else {
                // 一边读不懂或已经删了：留下读得懂的那一边
                if o != nil { result = ours } else if t != nil { result = theirs }
                if (ours == nil) != (theirs == nil) {
                    report.notes.append(L("《\(name)》在一台电脑上被删除、在另一台上改过，保留了下来。",
                                          "“\(name)” was deleted on one Mac and edited on the other; it was kept."))
                }
            }
        }

        let url = root.appendingPathComponent(path)
        if let result {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try result.write(to: url, options: .atomic)
            let add = git(["add", "--", path])
            if !add.ok { throw SyncError.git(add.message) }
        } else {
            _ = git(["rm", "-q", "--cached", "--", path])
        }
    }

    /// 真改到同一处时，把两边原样各留一份在本机，万一合并结果不是想要的还能找回。
    private func backup(name: String, ours: Data?, theirs: Data?) {
        guard let backupDir else { return }
        try? FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: Date())
        try? ours?.write(to: backupDir.appendingPathComponent("\(name) \(stamp) 本机.json"))
        try? theirs?.write(to: backupDir.appendingPathComponent("\(name) \(stamp) 另一台电脑.json"))
    }
}
