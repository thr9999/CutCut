import AVFoundation
import AppKit
import Observation

enum PlayerError: Error {
    case noVideo
}

/// 播放器。三个界面共用一个，各自只给它一个「播放范围」：
/// 拆分是全片，标记是一个片段，分场是一场戏。
@MainActor @Observable
final class PlayerController {
    @ObservationIgnored let player = AVPlayer()

    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    private(set) var fps: Double = 24
    private(set) var aspect: CGFloat = 16.0 / 9     // 画面的宽高比
    private(set) var hasVideo = false
    private(set) var rangeStart: Double = 0
    private(set) var rangeEnd: Double = 0

    var loop = true
    var rate: Float = 1 {
        didSet { if isPlaying { player.rate = rate } }
    }

    @ObservationIgnored var onTime: ((Double) -> Void)?
    @ObservationIgnored private(set) var asset: AVURLAsset?
    @ObservationIgnored private var track: AVAssetTrack?
    /// 画面轨里「片子的时间」和「素材的时间」的对照。播放器、切点用的都是片子的时间；
    /// 逐帧的游标用的是素材的时间，两边常常差着开头的几帧。
    @ObservationIgnored private var mapping: [CMTimeMapping] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var afterSeek: (() -> Void)?

    var frameDuration: Double { fps > 0 ? 1 / fps : 1.0 / 24 }

    /// 播放范围是不是只有片子的一部分。
    var scoped: Bool { rangeStart > 0.001 || rangeEnd < duration - 0.01 }

    // MARK: 载入

    func load(_ url: URL) async throws {
        unload()
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              duration.isFinite, duration > 0 else { throw PlayerError.noVideo }
        let nominal = try await track.load(.nominalFrameRate)
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let shown = CGRect(origin: .zero, size: natural).applying(transform)
        let pieces = try await track.load(.segments)

        self.asset = asset
        self.mapping = pieces.filter { !$0.isEmpty }.map(\.timeMapping)
        self.aspect = shown.height > 1 ? min(max(abs(shown.width / shown.height), 0.4), 3) : 16.0 / 9
        self.track = track
        self.fps = nominal > 0 ? Double(nominal) : 24
        self.duration = duration
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .pause
        hasVideo = true
        time = 0
        rangeStart = 0
        rangeEnd = duration

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30), queue: .main
        ) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reachedEnd() }
        }
        statusObserver = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            DispatchQueue.main.async { self?.isPlaying = playing }
        }
    }

    func unload() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        statusObserver?.invalidate()
        timeObserver = nil
        endObserver = nil
        statusObserver = nil
        player.replaceCurrentItem(with: nil)
        asset = nil
        track = nil
        mapping = []
        hasVideo = false
        isPlaying = false
        time = 0
        duration = 0
        rangeStart = 0
        rangeEnd = 0
        pendingSeek = nil
        afterSeek = nil
        seeking = false
    }

    private func tick(_ t: Double) {
        guard t.isFinite, !seeking, pendingSeek == nil else { return }
        time = t
        onTime?(t)
    }

    // MARK: 播放范围

    func setRange(start: Double, end: Double) {
        rangeStart = max(0, start)
        rangeEnd = min(max(end, rangeStart), duration)
        guard let item = player.currentItem else { return }
        if rangeEnd >= duration - 0.01 {
            item.forwardPlaybackEndTime = .invalid
        } else {
            // 停在这一段的最后一帧上，不露出下一段的第一帧
            item.forwardPlaybackEndTime = CMTime(seconds: rangeEnd - frameDuration * 0.25,
                                                 preferredTimescale: 600_000)
        }
    }

    private func reachedEnd() {
        if scoped && loop {
            seek(to: rangeStart) { [weak self] in
                guard let self else { return }
                self.player.rate = self.rate
            }
        }
    }

    // MARK: 播放、定位

    func pause() {
        player.pause()
    }

    func togglePlay() {
        guard hasVideo else { return }
        if isPlaying {
            pause()
            return
        }
        let atEnd = time >= rangeEnd - frameDuration * 1.5
        let outside = time < rangeStart - frameDuration * 0.5
        if atEnd || outside {
            // 已经放到这一段的结尾：从头再放
            seek(to: rangeStart) { [weak self] in
                guard let self else { return }
                self.player.rate = self.rate
            }
        } else {
            player.rate = rate
        }
    }

    /// 精确定位到某个时间。连续拖动时只追最新的位置。
    func seek(to target: Double, then: (() -> Void)? = nil) {
        guard hasVideo else { return }
        let t = min(max(target, 0), max(duration - 0.001, 0))
        time = t
        onTime?(t)
        pendingSeek = t
        if let then { afterSeek = then }
        if !seeking { performSeek() }
    }

    private func performSeek() {
        guard let target = pendingSeek else { return }
        pendingSeek = nil
        seeking = true
        player.seek(to: CMTime(seconds: target + PlayerController.inside, preferredTimescale: 600_000),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.seeking = false
                if self.pendingSeek != nil {
                    self.performSeek()
                } else if let action = self.afterSeek {
                    self.afterSeek = nil
                    action()
                }
            }
        }
    }

    /// 前进或后退几帧。不会走出当前的播放范围。
    func step(_ count: Int) {
        guard hasVideo, let item = player.currentItem, count != 0 else { return }
        pause()
        // 现在在哪一帧（正在定位的话，以要去的地方为准），要去的那一帧从什么时候开始
        let busy = seeking || pendingSeek != nil
        let playerTime = player.currentTime().seconds
        let now = busy || !playerTime.isFinite ? time : playerTime
        let here = frameStart(now)
        let target = frameStart(from: here, offset: count) ?? nearestFrameStart(here + Double(count) * frameDuration)
        if count > 0, target > rangeEnd - frameDuration * 0.5 { return }
        if count < 0, target < rangeStart - frameDuration * 0.5 { return }
        // 播放器自带的「走一帧」又快又顺，但只有正好停在一帧的起点上才准；
        // 停在一帧中间（刚暂停、刚拖过进度条）时它有时会多走一帧。那种时候直接定位到数好的那一帧。
        if busy || abs(now - here) > 0.001 {
            seek(to: target)
            return
        }
        item.step(byCount: count)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, !self.seeking, self.pendingSeek == nil else { return }
            let t = self.player.currentTime().seconds
            if t.isFinite {
                self.time = t
                self.onTime?(t)
            }
        }
    }

    /// 时间换算成播放器的格式时会有极小的舍入。往帧里面靠 0.2 毫秒（一帧有 40 毫秒左右），
    /// 保证「定位到某一帧的起点」看到的确实是那一帧，而不是前一帧。
    static let inside = 0.0002

    /// 这个时间所在的那一帧从什么时候开始。切点都落在帧的起点上。
    func frameStart(_ t: Double) -> Double {
        frameStart(at: CMTime(seconds: t + PlayerController.inside, preferredTimescale: 600_000))
            ?? snapByRate(t)
    }

    private func frameStart(at time: CMTime) -> Double? {
        guard let cursor = cursor(at: time) else { return nil }
        return max(0, start(of: cursor))
    }

    /// 片子的时间 → 素材的时间。
    private func mediaTime(_ film: Double) -> Double {
        guard let m = mapping.last(where: { film >= $0.target.start.seconds - 1e-6 }) ?? mapping.first else { return film }
        return m.source.start.seconds + (film - m.target.start.seconds)
    }

    /// 素材的时间 → 片子的时间。
    private func filmTime(_ media: Double) -> Double {
        guard let m = mapping.last(where: { media >= $0.source.start.seconds - 1e-6 }) ?? mapping.first else { return media }
        return m.target.start.seconds + (media - m.source.start.seconds)
    }

    /// 游标指着的那一帧从什么时候开始（片子的时间）。
    private func start(of cursor: AVSampleCursor) -> Double {
        filmTime(cursor.presentationTimeStamp.seconds)
    }

    /// 指着 time 所在那一帧的游标。片子给不了游标、或者对不上时是 nil。
    private func cursor(at time: CMTime) -> AVSampleCursor? {
        guard let track, track.canProvideSampleCursors else { return nil }
        let media = CMTime(seconds: mediaTime(time.seconds), preferredTimescale: 600_000)
        guard let cursor = track.makeSampleCursor(presentationTimeStamp: media) else { return nil }
        let pts = start(of: cursor)
        guard pts.isFinite, abs(pts - time.seconds) < frameDuration * 2 else { return nil }
        return cursor
    }

    private func cursor(atFrame start: Double) -> AVSampleCursor? {
        cursor(at: CMTime(seconds: start + PlayerController.inside, preferredTimescale: 600_000))
    }

    /// 从 start 开始的那一帧往后数 count 帧（负的是往前），那一帧从什么时候开始。数不到是 nil。
    private func frameStart(from start: Double, offset count: Int) -> Double? {
        guard let cursor = cursor(atFrame: start),
              cursor.stepInPresentationOrder(byCount: Int64(count)) == Int64(count) else { return nil }
        let pts = self.start(of: cursor)
        return pts.isFinite && pts < duration ? max(0, pts) : nil
    }

    /// 从 start 开始的这一帧的下一帧从什么时候开始。朝左的刀落在这里。
    /// 这一帧已经是最后一帧时，返回片长（也就是片尾那一刀的位置）。
    func frameStart(after start: Double) -> Double {
        if let cursor = cursor(atFrame: start) {
            guard cursor.stepInPresentationOrder(byCount: 1) != 0 else { return duration }
            let pts = self.start(of: cursor)
            if pts.isFinite, pts > start { return min(pts, duration) }
        }
        let next = snapByRate(start) + frameDuration
        return next > duration - frameDuration * 0.5 ? duration : next
    }

    /// time 所在的这一帧，和它前后各 radius 帧，各从什么时候开始。
    /// 一共 2 × radius + 1 个，中间那个是这一帧自己；片子外面的是 nil。
    func frameStarts(around time: Double, radius: Int) -> [Double?] {
        var out = [Double?](repeating: nil, count: radius * 2 + 1)
        let center = frameStart(time)
        out[radius] = center
        guard radius > 0 else { return out }
        if let here = cursor(atFrame: center),
           let back = here.copy() as? AVSampleCursor, let forward = here.copy() as? AVSampleCursor {
            for k in 1...radius {
                guard back.stepInPresentationOrder(byCount: -1) != 0 else { break }
                let pts = start(of: back)
                guard pts.isFinite else { break }
                out[radius - k] = max(0, pts)
            }
            for k in 1...radius {
                guard forward.stepInPresentationOrder(byCount: 1) != 0 else { break }
                let pts = start(of: forward)
                guard pts.isFinite, pts < duration else { break }
                out[radius + k] = pts
            }
        } else {
            let fd = frameDuration
            for k in 1...radius {
                let before = center - Double(k) * fd
                if before > -fd * 0.5 { out[radius - k] = max(0, before) }
                let after = center + Double(k) * fd
                if after < duration - fd * 0.5 { out[radius + k] = after }
            }
        }
        return out
    }

    /// 离这个时间最近的一帧的起点。
    func nearestFrameStart(_ t: Double) -> Double {
        frameStart(t + frameDuration / 2)
    }

    /// 现在画面上这一帧的起点。切一刀、加标记都用它：看到的是哪一帧，记下的就是哪一帧。
    func shownFrameStart() -> Double {
        if seeking || pendingSeek != nil { return frameStart(time) }
        let now = player.currentTime()
        guard now.isValid, now.isNumeric else { return frameStart(time) }
        // 播放器报的时间常常正好是一帧的起点，换算时差一丁点就会认成前一帧：
        // frameStart 会先往帧里面靠一点再找
        return frameStart(now.seconds)
    }

    private func snapByRate(_ t: Double) -> Double {
        let fd = frameDuration
        return max(0, ((t + 0.0005) / fd).rounded(.down) * fd)
    }
}

/// 取片子里某个时间的小图。
@MainActor
final class ThumbnailStore {
    private var generator: AVAssetImageGenerator?
    private var cache: [String: NSImage] = [:]
    private var generation = 0
    private let limiter = Limiter(3)
    // 看前后帧用的：一帧都不能差
    private var frameGenerator: AVAssetImageGenerator?
    private var frames: [String: NSImage] = [:]
    private var frameOrder: [String] = []
    private var frameQueue: [(key: String, start: Double)] = []          // 等着取的帧
    private var frameWaiters: [String: [CheckedContinuation<NSImage?, Never>]] = [:]
    private var frameBatchRunning = false
    /// 画面里真正有内容的那一块（0–1）。片子自带黑边时，小帧只画这一块。
    private(set) var crop = ThumbnailStore.fullFrame
    static let fullFrame = CGRect(x: 0, y: 0, width: 1, height: 1)

    func setAsset(_ asset: AVAsset?) {
        generation += 1
        cache = [:]
        frames = [:]
        frameOrder = []
        crop = ThumbnailStore.fullFrame
        // 还在等的都不用等了
        let waiting = frameWaiters
        frameWaiters = [:]
        frameQueue = []
        for list in waiting.values { list.forEach { $0.resume(returning: nil) } }
        generator?.cancelAllCGImageGeneration()
        frameGenerator?.cancelAllCGImageGeneration()
        guard let asset else {
            generator = nil
            frameGenerator = nil
            return
        }
        let exact = AVAssetImageGenerator(asset: asset)
        exact.appliesPreferredTrackTransform = true
        exact.maximumSize = CGSize(width: 256, height: 192)
        exact.requestedTimeToleranceBefore = .zero
        exact.requestedTimeToleranceAfter = .zero
        frameGenerator = exact
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 320, height: 180)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)
        generator = g
    }

    private func key(_ time: Double) -> String { String(format: "%.2f", time) }

    func cached(_ time: Double) -> NSImage? { cache[key(time)] }

    func load(_ time: Double) async -> NSImage? {
        let k = key(time)
        if let image = cache[k] { return image }
        guard let generator else { return nil }
        let myGeneration = generation
        await limiter.acquire()
        defer { Task { await limiter.release() } }
        if Task.isCancelled || myGeneration != generation { return nil }
        guard let result = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) else {
            return nil
        }
        let image = NSImage(cgImage: result.image, size: .zero)
        if myGeneration == generation { cache[k] = image }
        return image
    }
}

extension ThumbnailStore {
    private func frameKey(_ start: Double) -> String { String(format: "%.4f", start) }

    /// 从 start 开始的那一帧的图，已经取过才有。
    func cachedFrame(_ start: Double) -> NSImage? { frames[frameKey(start)] }

    /// 小帧只画画面里的哪一块。换了就把取过的都扔掉重取。
    func setCrop(_ area: CGRect) {
        guard area != crop else { return }
        crop = area
        frames = [:]
        frameOrder = []
    }

    /// 取从 start 开始的那一帧，一帧不差。
    /// 同一时刻要的帧攒成一批、按时间顺序一起取：相邻的帧接着往下解就行，不用每一帧都从头找。
    func loadFrame(_ start: Double) async -> NSImage? {
        let k = frameKey(start)
        if let image = frames[k] { return image }
        guard frameGenerator != nil else { return nil }
        return await withCheckedContinuation { continuation in
            if frameWaiters[k] != nil {
                frameWaiters[k]?.append(continuation)
                return
            }
            frameWaiters[k] = [continuation]
            frameQueue.append((k, start))
            if !frameBatchRunning {
                frameBatchRunning = true
                Task { @MainActor [weak self] in
                    await Task.yield()          // 等这一轮里其他格子也报上来
                    await self?.runFrameBatches()
                }
            }
        }
    }

    private func runFrameBatches() async {
        defer { frameBatchRunning = false }
        while !frameQueue.isEmpty, let frameGenerator {
            let batch = frameQueue.sorted { $0.start < $1.start }
            frameQueue = []
            let myGeneration = generation
            let times = batch.map { CMTime(seconds: $0.start + PlayerController.inside, preferredTimescale: 600_000) }
            var answered = Set<String>()
            var position = 0
            for await result in frameGenerator.images(for: times) {
                guard myGeneration == generation else { return }      // 换片子了：等的人已经都打发走了
                let i = times.firstIndex { CMTimeCompare($0, result.requestedTime) == 0 } ?? position
                position += 1
                guard batch.indices.contains(i), !answered.contains(batch[i].key) else { continue }
                let k = batch[i].key
                var image: NSImage?
                if let whole = try? result.image {
                    image = NSImage(cgImage: ThumbnailStore.cut(whole, to: crop), size: .zero)
                }
                if let image {
                    frames[k] = image
                    frameOrder.append(k)
                    if frameOrder.count > 320 { frames[frameOrder.removeFirst()] = nil }
                }
                answered.insert(k)
                frameWaiters.removeValue(forKey: k)?.forEach { $0.resume(returning: image) }
            }
            guard myGeneration == generation else { return }
            for item in batch where !answered.contains(item.key) {
                frameWaiters.removeValue(forKey: item.key)?.forEach { $0.resume(returning: nil) }
            }
        }
    }

    private static func cut(_ image: CGImage, to area: CGRect) -> CGImage {
        guard area != fullFrame else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let rect = CGRect(x: (area.minX * w).rounded(), y: (area.minY * h).rounded(),
                          width: (area.width * w).rounded(), height: (area.height * h).rounded())
        return image.cropping(to: rect) ?? image
    }

    /// 有的片子把黑边压进了画面里（比如 4:3 的老片做成 16:9 的文件，左右各一条黑边）。
    /// 在全片里均匀地看十几帧：从头到尾一直是黑的那几条边就是黑边。
    /// 返回真正有画面的那一块（0–1，从左上角算）；拿不准就当作没有黑边。
    nonisolated static func pictureArea(of asset: AVAsset, duration: Double) async -> CGRect {
        guard duration > 2 else { return fullFrame }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        generator.requestedTimeToleranceBefore = .positiveInfinity      // 随便哪一帧都行，要的是快
        generator.requestedTimeToleranceAfter = .positiveInfinity
        let samples = 16
        let times = (0..<samples).map {
            CMTime(seconds: duration * (Double($0) + 0.5) / Double(samples), preferredTimescale: 600)
        }
        // 每个点在这十几帧里最亮的时候有多亮
        var width = 0, height = 0, used = 0
        var peak: [UInt8] = []
        for await result in generator.images(for: times) {
            guard let image = try? result.image else { continue }
            if width == 0 {
                width = image.width
                height = image.height
                peak = [UInt8](repeating: 0, count: width * height)
            }
            guard image.width == width, image.height == height, let gray = brightness(of: image) else { continue }
            for i in 0..<peak.count where gray[i] > peak[i] { peak[i] = gray[i] }
            used += 1
        }
        guard used >= 8, width >= 48, height >= 48 else { return fullFrame }

        // 一列（一行）里超过一半的点亮过，才算有画面。黑边里的台标、水印只占一小截，不算。
        let dark: UInt8 = 30
        func columns(_ rows: Range<Int>) -> Range<Int>? {
            let lit = (0..<width).filter { x in
                rows.reduce(0) { $0 + (peak[$1 * width + x] > dark ? 1 : 0) } * 2 > rows.count
            }
            guard let first = lit.first, let last = lit.last else { return nil }
            return first..<(last + 1)
        }
        func rows(_ columns: Range<Int>) -> Range<Int>? {
            let lit = (0..<height).filter { y in
                columns.reduce(0) { $0 + (peak[y * width + $1] > dark ? 1 : 0) } * 2 > columns.count
            }
            guard let first = lit.first, let last = lit.last else { return nil }
            return first..<(last + 1)
        }
        guard let roughColumns = columns(0..<height), let ys = rows(roughColumns), let xs = columns(ys) else {
            return fullFrame
        }
        // 一条边至少占 2% 才算黑边；算的话再往里收一个点，不留黑线
        func trim(_ range: Range<Int>, _ size: Int) -> (CGFloat, CGFloat) {
            let least = max(2, size / 50)
            let a = range.lowerBound >= least ? range.lowerBound + 1 : 0
            let b = size - range.upperBound >= least ? range.upperBound - 1 : size
            return (CGFloat(a) / CGFloat(size), CGFloat(b) / CGFloat(size))
        }
        let (x0, x1) = trim(xs, width), (y0, y1) = trim(ys, height)
        guard x1 - x0 >= 0.4, y1 - y0 >= 0.4 else { return fullFrame }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// 一张图每个点的亮度，一行一行从上到下。
    private nonisolated static func brightness(of image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? pixels : nil
    }
}

/// 同时最多取几张小图，免得一下子把解码器塞满。
actor Limiter {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) {
        available = count
    }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            available += 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}
