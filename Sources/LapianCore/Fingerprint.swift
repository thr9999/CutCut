import CryptoKit
import Foundation

/// 影片指纹：证明「是不是当时拉片用的那个文件」。
public enum Fingerprint {
    public static let chunkSize = 4 * 1024 * 1024

    public struct Sampled: Equatable, Sendable {
        public let fingerprint: String
        public let size: Int64
    }

    /// 抽样指纹：文件大小 + 头、中、尾各 4 MB。几乎瞬间算完。
    public static func sampled(of url: URL) throws -> Sampled {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = Int64(try handle.seekToEnd())
        var hasher = SHA256()
        hasher.update(data: Data("lapian-s1\n\(size)\n".utf8))
        let chunk = Int64(chunkSize)
        if size <= 3 * chunk {
            try handle.seek(toOffset: 0)
            while let data = try handle.read(upToCount: chunkSize), !data.isEmpty {
                hasher.update(data: data)
            }
        } else {
            for offset in [0, size / 2 - chunk / 2, size - chunk] {
                try handle.seek(toOffset: UInt64(offset))
                var remaining = chunkSize
                while remaining > 0, let data = try handle.read(upToCount: remaining), !data.isEmpty {
                    hasher.update(data: data)
                    remaining -= data.count
                }
            }
        }
        return Sampled(fingerprint: "s1:" + hex(hasher.finalize()), size: size)
    }

    /// 全量 SHA-256：整个文件读一遍。被取消时返回 nil。
    public static func full(of url: URL, shouldCancel: () -> Bool = { false }) throws -> String? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            if shouldCancel() { return nil }
            guard let data = try handle.read(upToCount: chunkSize), !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return "sha256:" + hex(hasher.finalize())
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
