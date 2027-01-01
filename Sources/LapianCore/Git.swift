import Foundation

/// 跑一条命令的结果。
public struct CommandOutput: Sendable {
    public let status: Int32
    public let stdout: Data
    public let stderr: String
    public let timedOut: Bool

    public var ok: Bool { status == 0 && !timedOut }
    public var text: String { String(decoding: stdout, as: UTF8.self) }
    public var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 给人看的简短错误。
    public var message: String {
        if timedOut { return L("等了太久没有回应", "Timed out waiting for a reply") }
        return CommandOutput.pick(from: stderr)
    }

    /// 从一大段报错里挑最说明问题的那一行。
    /// 「没有权限」「找不到仓库」这种具体的，排在笼统的「读不到远程仓库」前面。
    public static func pick(from stderr: String) -> String {
        let lines = stderr.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.contains(where: { $0.contains("Permission denied (publickey)") }) {
            return L("GitHub 不认识这台电脑的钥匙（Permission denied）", "GitHub doesn't recognise this Mac's key (Permission denied)")
        }
        let generic = "fatal: Could not read from remote repository."
        func flagged(_ line: String) -> Bool {
            line.hasPrefix("fatal:") || line.hasPrefix("error:") || line.hasPrefix("ERROR:")
        }
        return lines.last { $0.hasPrefix("ERROR:") }
            ?? lines.last { flagged($0) && $0 != generic }
            ?? lines.last(where: flagged)
            ?? lines.last ?? L("没有说明原因", "No reason given")
    }
}

public enum Command {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    private final class Buffer: @unchecked Sendable {
        var data = Data()
    }

    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.lock(); value += 1; lock.unlock() }
        func get() -> Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    private static let tally = Tally()

    /// 到现在一共跑过几条外部命令（git 这些）。自检用它确认「本地使用」时一条都没跑。
    public static var runCount: Int { tally.get() }

    /// 跑一条命令并等它结束。超时就结束它。
    public static func run(_ executable: String, _ args: [String], cwd: URL? = nil,
                           env: [String: String] = [:], input: Data? = nil,
                           timeout: TimeInterval = 60) -> CommandOutput {
        tally.add()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        if let cwd { process.currentDirectoryURL = cwd }
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in env { environment[key] = value }
        process.environment = environment
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let inPipe = input == nil ? nil : Pipe()
        if let inPipe {
            process.standardInput = inPipe
        } else {
            process.standardInput = FileHandle.nullDevice
        }

        do {
            try process.run()
        } catch {
            return CommandOutput(status: -1, stdout: Data(), stderr: error.localizedDescription, timedOut: false)
        }
        if let inPipe, let input {
            // 要喂给命令的话很短，一次写完就关上
            try? inPipe.fileHandleForWriting.write(contentsOf: input)
            try? inPipe.fileHandleForWriting.close()
        }

        let out = Buffer(), err = Buffer()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            out.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            err.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let timedOut = Flag()
        let killer = DispatchWorkItem {
            if process.isRunning {
                timedOut.set()
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        process.waitUntilExit()
        killer.cancel()
        _ = group.wait(timeout: .now() + 5)

        return CommandOutput(status: process.terminationStatus, stdout: out.data,
                             stderr: String(decoding: err.data, as: UTF8.self), timedOut: timedOut.get())
    }
}

/// 在一个文件夹里跑 git。
public struct Git: Sendable {
    public static let path = "/usr/bin/git"

    public var cwd: URL
    public var config: [String] = []
    public var env: [String: String] = [:]

    public init(cwd: URL) {
        self.cwd = cwd
    }

    /// Mac 上的 git 属于「命令行开发者工具」。没装的话 /usr/bin/git 只会弹安装提示。
    public static func isInstalled() -> Bool {
        Command.run("/usr/bin/xcode-select", ["-p"], timeout: 10).ok
    }

    @discardableResult
    public func run(_ args: [String], input: Data? = nil, timeout: TimeInterval = 60) -> CommandOutput {
        var environment = env
        environment["GIT_TERMINAL_PROMPT"] = "0"   // 绝不停下来等人输入密码
        environment["LC_ALL"] = "en_US.UTF-8"
        return Command.run(Git.path, config + args, cwd: cwd, env: environment, input: input, timeout: timeout)
    }

    /// 这台电脑上有没有存着这个网站的登录（https 地址要用它才传得上去）。
    /// 只看已经存着的，绝不停下来问密码。公开的仓库不登录也读得到，所以光能读不算数。
    public static func hasStoredLogin(host: String) -> Bool {
        var git = Git(cwd: FileManager.default.temporaryDirectory)
        git.env["GIT_ASKPASS"] = "/usr/bin/false"
        let result = git.run(["credential", "fill"], input: Data("protocol=https\nhost=\(host)\n\n".utf8), timeout: 15)
        guard result.ok else { return false }
        return result.text.split(separator: "\n").contains { $0.hasPrefix("password=") && $0.count > "password=".count }
    }
}

/// 同步用的专用钥匙（SSH 密钥）。公钥由用户贴到 GitHub 仓库的 Deploy keys 里。
public enum SyncKey {
    public static func publicKey(at keyURL: URL) -> String? {
        let pub = URL(fileURLWithPath: keyURL.path + ".pub")
        guard let text = try? String(contentsOf: pub, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 没有钥匙就生成一把，返回公钥。
    public static func ensure(at keyURL: URL, comment: String) throws -> String {
        if let existing = publicKey(at: keyURL), FileManager.default.fileExists(atPath: keyURL.path) {
            return existing
        }
        try FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: keyURL)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: keyURL.path + ".pub"))
        let result = Command.run("/usr/bin/ssh-keygen",
                                 ["-t", "ed25519", "-N", "", "-C", comment, "-f", keyURL.path, "-q"], timeout: 30)
        guard result.ok, let pub = publicKey(at: keyURL) else {
            throw SyncError.setup(L("生成同步钥匙失败：\(result.message)", "Couldn't create the sync key: \(result.message)"))
        }
        return pub
    }

    /// 让 git 用这把钥匙连接，不碰用户自己的 SSH 设置。
    public static func sshCommand(keyURL: URL, knownHosts: URL) -> String {
        func quote(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return [
            "/usr/bin/ssh", "-i", quote(keyURL.path),
            "-o", "IdentitiesOnly=yes",
            "-o", "UserKnownHostsFile=" + quote(knownHosts.path),
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=12",
            "-o", "ServerAliveInterval=15",
        ].joined(separator: " ")
    }
}

/// 把用户粘贴的仓库地址，整理成几种可以尝试的连接方式。
public struct RemoteCandidate: Equatable, Sendable {
    public var url: String
    public var needsKey: Bool
}

public enum RemoteAddress {
    /// (主机, 所有者/仓库名)
    public static func parse(_ input: String) -> (host: String, path: String)? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix(".git") { s.removeLast(4) }
        if s.hasPrefix("https://") || s.hasPrefix("http://") {
            guard let comps = URLComponents(string: s), let host = comps.host else { return nil }
            let parts = comps.path.split(separator: "/").map(String.init)
            guard parts.count >= 2 else { return nil }
            return (host, parts[0] + "/" + parts[1])
        }
        if s.hasPrefix("git@"), let colon = s.firstIndex(of: ":") {
            let host = String(s[s.index(s.startIndex, offsetBy: 4)..<colon])
            let path = String(s[s.index(after: colon)...])
            guard !host.isEmpty, path.contains("/") else { return nil }
            return (host, path)
        }
        return nil
    }

    public static func candidates(for input: String) -> [RemoteCandidate] {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return [] }
        if s.hasPrefix("/") || s.hasPrefix("file://") {
            return [RemoteCandidate(url: s, needsKey: false)]
        }
        if s.hasPrefix("ssh://") {
            return [RemoteCandidate(url: s, needsKey: true)]
        }
        guard let (host, path) = parse(s) else { return [] }
        var list = [
            RemoteCandidate(url: "https://\(host)/\(path).git", needsKey: false),
            RemoteCandidate(url: "git@\(host):\(path).git", needsKey: true),
        ]
        if host == "github.com" {
            // 有些网络封了 22 端口，GitHub 另外开了 443
            list.append(RemoteCandidate(url: "ssh://git@ssh.github.com:443/\(path).git", needsKey: true))
        }
        return list
    }

    /// GitHub 上往账号里添加钥匙的页面。加到账号里只用做一次，这个账号下每部片子的仓库都能用。
    public static func accountKeyPage(for input: String) -> URL? {
        guard let (host, _) = parse(input), host == "github.com" else { return nil }
        return URL(string: "https://github.com/settings/ssh/new")
    }

    /// GitHub 上给这个仓库添加 Deploy key 的页面。
    public static func deployKeyPage(for input: String) -> URL? {
        guard let (host, path) = parse(input), host == "github.com" else { return nil }
        return URL(string: "https://github.com/\(path)/settings/keys/new")
    }
}

public enum SyncError: Error, LocalizedError {
    case setup(String)
    case git(String)

    public var errorDescription: String? {
        switch self {
        case .setup(let text), .git(let text): return text
        }
    }
}
