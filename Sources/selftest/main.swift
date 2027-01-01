import Foundation
import LapianCore

// 地基的自测：不开界面，把工程格式、切分、分场、指纹、合并、同步各跑一遍。
// 用法：selftest [旧软件的「记录.json」所在文件夹]

setvbuf(stdout, nil, _IONBF, 0)

var passed = 0
var failed = 0

func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
    if ok {
        passed += 1
        print("  ✓ \(name)")
    } else {
        failed += 1
        print("  ✗ \(name)  \(detail())")
    }
}

func section(_ name: String) { print("\n【\(name)】") }

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("lapian-selftest-\(UUID().uuidString)")
try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmp) }

// MARK: 落刀

/// 一个干脆的切点：前一段在这里闭合，后一段从这里开始（两刀背靠背）。
extension Project {
    mutating func hardCut(at t: Double, duration: Double) {
        cut(at: t, facing: .left, duration: duration)
        cut(at: t, facing: .right, duration: duration)
    }
}

func kinds(_ p: Project) -> String { p.segments.map { $0.kind.rawValue }.joined(separator: ",") }
/// 把刀画出来：[0 ]10 [10 …
func drawing(_ p: Project, _ duration: Double) -> String {
    p.knives(duration: duration).map { "\($0.facing.glyph)\(Int($0.t))" }.joined(separator: " ")
}

section("落刀（测试里一帧算 1 秒：停在第 n 帧，朝右的刀落在 n，朝左的刀落在 n+1）")
var p = Project.new(title: "测试片", video: VideoRef(name: "测试片.mp4"), deviceName: "甲")
let D = 1000.0
check(p.segments.count == 1 && p.segments[0].state == .closed && p.segments[0].kind == .shot,
      "新工程只有片头片尾两刀，整部片子是闭合的一段")
check(p.knives(duration: D) == [Knife(t: 0, facing: .right, fixed: true), Knife(t: D, facing: .left, fixed: true)],
      "片头那一刀朝右，片尾那一刀朝左", drawing(p, D))
check(p.defaultFacing(atFrame: 9) == .left, "片头之后的第一刀默认朝左（和前一刀相反）")

// 停在第 9 帧落刀：朝左，落在这一帧后面
check(p.cut(at: 10, facing: .left, duration: D) != .fixed && p.segments.count == 2, "朝左落一刀：切成两段")
check(p.segments[0].state == .closed && p.segments[0].kind == .shot, "前一段 [ … ] 闭合了，是镜头")
check(p.segments[1].state == .open && p.segments[1].kind == .uncut, "后一段 ] … ] 还没闭合，不算镜头")
check(p.defaultFacing(atFrame: 9) == .left, "还停在第 9 帧：前面最近的仍是片头那刀，默认还是朝左")
if case .exists = p.cut(at: 10.004, facing: .left, duration: D) { check(true, "同一条缝、同一个朝向，再落一次不变") }
else { check(false, "同一条缝、同一个朝向，再落一次不变") }
check(p.defaultFacing(atFrame: 10) == .right, "走到第 10 帧：前面最近的是那刀朝左的，默认朝右")

// 走到第 10 帧落刀：朝右，落在这一帧前面——和刚才那刀在同一条缝里背靠背
check(p.cut(at: 10, facing: .right, duration: D) != .fixed && p.segments.count == 2,
      "同一条缝再落一刀朝右的：不多切一段，两刀背靠背")
check(p.segments[1].state == .closed && p.segments[1].kind == .shot, "后一段从这里开始，到片尾那一刀闭合")
check(drawing(p, D) == "[0 ]10 [10 ]1000", "刀的样子", drawing(p, D))
check(p.defaultFacing(atFrame: 10) == .left, "背靠背的两刀，朝右的算在后面：下一刀默认朝左")

p.hardCut(at: 20, duration: D)
p.cut(at: 35, facing: .left, duration: D)
check(kinds(p) == "shot,shot,shot,uncut", "一刀一刀切出三个镜头，剩下的还没闭合", kinds(p))

// 隔一段再开刀：中间夹着的是间隔
check(p.defaultFacing(atFrame: 600) == .right, "收了尾之后，下一刀默认朝右")
p.cut(at: 600, facing: .right, duration: D)
check(p.segments[3].state == .gap && p.segments[3].kind == .gap, "] … [ 两刀都背对着的那一段是间隔，不是镜头")
p.cut(at: 610, facing: .left, duration: D)
check(kinds(p) == "shot,shot,shot,gap,shot,uncut", "跳过去接着切出镜头", kinds(p))
check(drawing(p, D) == "[0 ]10 [10 ]20 [20 ]35 [600 ]610 ]1000", "刀的样子", drawing(p, D))
var l = p.layout(duration: D)
check(l.segments.filter { $0.seg.kind == .shot }.map(\.label) == ["镜头 1", "镜头 2", "镜头 3", "镜头 4"],
      "没分场时按全片顺序叫「镜头 N」", l.segments.map(\.label).joined(separator: ","))
check(l.segments[3].label == "间隔" && l.segments[5].label == "未闭合", "间隔和未闭合不占镜号")

// 片头片尾那两刀是固定的
check(p.cut(at: 0, facing: .left, duration: D) == .fixed && p.cut(at: D, facing: .right, duration: D) == .fixed,
      "片头片尾落不了别的刀")
if case .exists = p.cut(at: 0, facing: .right, duration: D) { check(true, "片头本来就有一刀朝右的") }
else { check(false, "片头本来就有一刀朝右的") }

// 按住 C 硬选一个方向
var q = Project.new(title: "选方向", video: VideoRef(name: "x.mp4"), deviceName: "甲")
q.cut(at: 50, facing: .right, duration: D)
check(q.segments[0].state == .open && q.segments[0].kind == .uncut && q.segments[1].state == .closed,
      "片头之后硬落一刀朝右的：前面 [ … [ 没闭合，后面闭合")
q.cut(at: 80, facing: .right, duration: D)
check(kinds(q) == "uncut,uncut,shot", "连着两刀朝右：中间那段也没闭合", kinds(q))
q.cut(at: 80, facing: .left, duration: D)
check(kinds(q) == "uncut,shot,shot", "补一刀朝左的，中间那段就闭合了", kinds(q))

// 去掉前一刀
check(p.lastKnife(uptoFrame: 9, next: 10, duration: D) == Knife(t: 10, facing: .left),
      "停在第 9 帧：贴在这一帧后面的那刀朝左的，算这一帧上的")
check(p.lastKnife(uptoFrame: 10, next: 11, duration: D) == Knife(t: 10, facing: .right),
      "停在第 10 帧：背靠背的两刀里，先去掉朝右的")
check(p.lastKnife(uptoFrame: 5, next: 6, duration: D).fixed, "前面只有片头那一刀时，它去不掉")
check(p.lastKnife(uptoFrame: 300, next: 301, duration: D) == Knife(t: 35, facing: .left), "隔得远也找得到前一刀")
var r1 = p
check(r1.removeKnife(at: 10, facing: .right) && r1.segments.count == 6 && r1.segments[1].kind == .uncut,
      "去掉朝右的那一刀：切点还在，后一段变回未闭合", kinds(r1))
check(r1.removeKnife(at: 10, facing: .left) && r1.segments.count == 5 && abs(r1.segments[1].t - 20) < 0.001
      && r1.segments[0].kind == .shot, "两刀都去掉：切点没了，前后并成一段", kinds(r1))
check(!r1.removeKnife(at: 10, facing: .left), "没有刀的地方去不掉东西")

// 旧格式（切点没有朝向）读进来
let oldFormat = """
{"format":3,"id":"旧","title":"旧","video":{"name":"x.mp4"},"modifiedAt":"2026-12-20T04:53:43Z","modifiedBy":"甲",
 "segments":[{"id":"a","t":0,"kind":"uncut"},{"id":"b","t":10,"kind":"shot","desc":"留着"},{"id":"c","t":20,"kind":"transition"},
             {"id":"d","t":30,"kind":"uncut"},{"id":"e","t":40,"kind":"shot"},{"id":"f","t":50,"kind":"uncut"},{"id":"g","t":60,"kind":"uncut"}]}
"""
let upgraded = try ProjectLibrary.decode(Data(oldFormat.utf8))
check(upgraded.format == 4 && kinds(upgraded) == "uncut,shot,transition,uncut,shot,uncut,uncut" && upgraded.segments[1].desc == "留着",
      "旧工程读进来：切好的仍是切好的，没切的仍是未闭合", kinds(upgraded))
check(upgraded.segments.allSatisfy { $0.kind == .uncut || $0.state == .closed }, "旧工程里切好的片段两边都补上了刀")
let allUncut = """
{"format":3,"id":"旧2","title":"旧2","video":{"name":"x.mp4"},"modifiedAt":"2026-12-20T04:53:43Z","modifiedBy":"甲",
 "segments":[{"id":"a","t":0,"kind":"uncut"},{"id":"b","t":10,"kind":"uncut","desc":"测试"},{"id":"c","t":20,"kind":"uncut"}]}
"""
let upgraded2 = try ProjectLibrary.decode(Data(allUncut.utf8))
check(upgraded2.segments.count == 3 && kinds(upgraded2) == "uncut,uncut,shot" && upgraded2.segments[1].desc == "测试",
      "旧工程全是没切的：切点都留着，最后一段被片尾那一刀闭合", kinds(upgraded2))

// 在镜头中间补切一刀
p.segments[1].desc = "第二个镜头的描述"
p.hardCut(at: 15, duration: D)
check(p.segments[1].desc == "第二个镜头的描述" && p.segments[2].desc.isEmpty && p.segments[2].kind == .shot,
      "补切一刀：描述留在前半段")
check(p.mergeWithPrevious(id: p.segments[2].id) && p.segments[1].desc == "第二个镜头的描述", "合并回去")
check(p.moveStart(id: p.segments[1].id, to: 11, duration: D) && p.segments[1].t == 11, "挪切点")
check(!p.moveStart(id: p.segments[1].id, to: 25, duration: D), "切点挪不过下一个切点")
p.moveStart(id: p.segments[1].id, to: 10, duration: D)

// MARK: 分场

section("分场和编号")
let ids = p.segments.map(\.id)
check(p.groupScene(ids: [ids[1], ids[2]]), "两个镜头归成一场")
p.setScene(startID: ids[1], title: "进村", note: "这场戏的分析")
l = p.layout(duration: D)
check(l.segments[0].label == "镜头 1", "场外的镜头仍叫「镜头 1」", l.segments[0].label)
check(l.segments[1].label == "1-1" && l.segments[2].label == "1-2", "场内的镜头叫 1-1、1-2",
      l.segments.map(\.label).joined(separator: ","))
check(l.fullName(of: l.segments[2]) == "第 1 场（进村）第 2 个镜头", "完整说法", l.fullName(of: l.segments[2]))
check(l.scenes.map(\.name) == ["还没分场", "第 1 场 进村", "还没分场"], "场的名字", l.scenes.map(\.name).joined(separator: ","))
check(l.scenes[1].shotCount == 2 && abs(l.scenes[1].duration - 25) < 0.001, "场的镜头数和时长")
check(!p.groupScene(ids: [ids[0], ids[2]]), "不连续的镜头不能归成一场")

p.setKind(id: ids[2], kind: .transition)
l = p.layout(duration: D)
check(l.segments[2].label == "转场" && l.scenes[1].shotCount == 1, "转场不占镜号、不算镜头数")
p.setKind(id: ids[2], kind: .shot)

// 在场里补切一刀，编号自动重排
p.hardCut(at: 12, duration: D)
l = p.layout(duration: D)
check(l.segments.filter { $0.sceneNumber == 1 }.map(\.label) == ["1-1", "1-2", "1-3"], "场内补切后编号重排",
      l.segments.map(\.label).joined(separator: ","))
p.mergeWithPrevious(id: p.segments[2].id)

// 合并掉一场的第一个镜头，场还在
p.mergeWithPrevious(id: ids[1])
l = p.layout(duration: D)
check(l.scenes.contains { $0.marker.title == "进村" && $0.startID == ids[2] }, "合并掉一场的第一个镜头，场还在")

p.ungroupScene(startID: ids[2])
l = p.layout(duration: D)
check(l.scenes.count == 1 && !l.scenes[0].isReal, "取消一场后零散的并到一起")

p.groupScene(ids: [ids[0]])
p.groupScene(ids: [ids[2]])
p.toggleActStart(sceneStartID: ids[2])
p.setAct(sceneStartID: ids[2], title: "第二部分")
l = p.layout(duration: D)
check(l.scenes[1].actNumber == 1 && l.scenes[1].actTitle == "第二部分" && l.scenes[0].actNumber == nil, "分幕")

// MARK: 存盘

section("存盘")
let library = ProjectLibrary(root: tmp.appendingPathComponent("片库"))
p.marks = [Mark(t: 12.5, text: "人物入画")]
let entry = try library.add(p)
let loaded = try library.load(folder: entry.folder)
check(loaded == entry.project, "存盘再读回来一样")
let bytes1 = try Data(contentsOf: library.fileURL(in: entry.folder))
check(try !library.save(loaded, in: entry.folder), "内容没变就不写盘")
check(try ProjectLibrary.encode(loaded) == bytes1, "同样的内容写出来一个字节都不差")
let second = try library.add(Project.new(title: "测试片", video: VideoRef(name: "x.mp4"), deviceName: "甲"))
check(second.folder.lastPathComponent == "测试片 2" && second.project.title == "测试片 2", "同名的片子自动加序号")
check(library.list().entries.count == 2, "片库列出两部片子")
try Data("{ 坏掉的文件".utf8).write(to: library.root.appendingPathComponent("测试片 2/工程.json"))
check(library.list().unreadable == ["测试片 2"], "读不懂的工程单独列出，不会被当成空工程")
var future = p
future.format = 99
let futureData = try ProjectLibrary.encode(future)
do {
    _ = try ProjectLibrary.decode(futureData, name: "x")
    check(false, "更新版本的工程拒绝打开")
} catch { check(true, "更新版本的工程拒绝打开") }

// MARK: 旧记录

section("旧软件的记录")
let legacyRoot = tmp.appendingPathComponent("拉片数据")
let legacyFolder = legacyRoot.appendingPathComponent("七武士")
try fm.createDirectory(at: legacyFolder, withIntermediateDirectories: true)
let sample = """
{"videoRelative":"../影片/七武士.mp4","duration":12424.49,"version":2,"video":"/另一台电脑/七武士.mp4","position":4309.35,
 "cuts":[{"note":"","t":0,"scene":{"name":"","real":false},"act":{"name":"","real":false},"id":"A"},
         {"note":"测试","t":2830.161,"id":"B"},{"note":"短镜头","t":2835.5,"id":"C"},
         {"note":"这是一个XX镜头","t":3597.9082333333336,"id":"E","scene":{"name":"决战","real":true}}]}
"""
try Data(sample.utf8).write(to: legacyFolder.appendingPathComponent("记录.json"))
let imported = try Legacy.load(folder: legacyFolder, dataRoot: legacyRoot, deviceName: "甲")
check(imported.project.segments.count == 4 && imported.project.id == "legacy-A", "旧记录变成片段")
check(imported.project.segments.map(\.kind) == [.uncut, .shot, .uncut, .uncut], "旧记录里过长的片段算还没切",
      imported.project.segments.map { $0.kind.rawValue }.joined(separator: ","))
check(imported.project.segments[1].desc == "测试", "旧记录的文字进了描述")
check(imported.project.segments[3].scene == Marker(title: "决战", real: true), "旧记录的分场保留")
check(imported.videoCandidates.contains { $0.path.hasSuffix("/影片/七武士.mp4") } && imported.position == 4309.35,
      "旧记录的影片线索和播放位置留作本机信息")
check(Legacy.folders(in: legacyRoot).count == 1, "找到旧数据里的片子")
if CommandLine.arguments.count > 1 {
    let real = URL(fileURLWithPath: CommandLine.arguments[1])
    if let realImport = try? Legacy.load(folder: real, dataRoot: real.deletingLastPathComponent(), deviceName: "甲") {
        check(true, "真实的旧记录《\(real.lastPathComponent)》读得进来：\(realImport.project.segments.count) 个片段")
    } else {
        check(false, "真实的旧记录读得进来")
    }
}

// MARK: 指纹

section("影片指纹")
func makeFile(_ name: String, size: Int, seed: UInt8) throws -> URL {
    let url = tmp.appendingPathComponent(name)
    var data = Data(count: size)
    data.withUnsafeMutableBytes { raw in
        let buf = raw.bindMemory(to: UInt8.self)
        var x = UInt32(seed) &+ 12345
        for i in 0..<size {
            x = x &* 1664525 &+ 1013904223
            buf[i] = UInt8(truncatingIfNeeded: x >> 16)
        }
    }
    try data.write(to: url)
    return url
}
let big = try makeFile("大.bin", size: 14 * 1024 * 1024, seed: 1)
let bigCopy = tmp.appendingPathComponent("大 的副本.bin")
try fm.copyItem(at: big, to: bigCopy)
let f1 = try Fingerprint.sampled(of: big), f2 = try Fingerprint.sampled(of: bigCopy)
check(f1 == f2 && f1.size == 14 * 1024 * 1024, "同一个文件换个名字、换个位置，指纹一样")
var tail = try Data(contentsOf: big)
tail[tail.count - 5] ^= 0xFF
let bigTail = tmp.appendingPathComponent("大-尾部改了.bin")
try tail.write(to: bigTail)
check(try Fingerprint.sampled(of: bigTail).fingerprint != f1.fingerprint, "内容变了指纹就变")
let other = try makeFile("另一个.bin", size: 14 * 1024 * 1024 + 1, seed: 1)
check(try Fingerprint.sampled(of: other).fingerprint != f1.fingerprint, "大小不同指纹不同")
let small = try makeFile("小.bin", size: 5000, seed: 2)
check(try Fingerprint.sampled(of: small).fingerprint.hasPrefix("s1:"), "小文件也能算")
let fullA = try Fingerprint.full(of: big), fullB = try Fingerprint.full(of: bigCopy)
check(fullA != nil && fullA == fullB, "全量校验一致")
check(try Fingerprint.full(of: bigTail) != fullA, "全量校验能发现改动")

// MARK: 合并

section("两台电脑的改动合并")
var base = Project.new(title: "合并", video: VideoRef(name: "合并.mp4"), deviceName: "甲")
base.hardCut(at: 10, duration: D)
base.hardCut(at: 20, duration: D)
base.hardCut(at: 30, duration: D)
base.modifiedAt = Date(timeIntervalSince1970: 1000)
var mine = base, yours = base
mine.segments[0].desc = "甲写的描述"
mine.modifiedAt = Date(timeIntervalSince1970: 2000)
yours.segments[0].size = "全景"
yours.segments[1].desc = "乙写的描述"
yours.hardCut(at: 40, duration: D)
yours.modifiedAt = Date(timeIntervalSince1970: 3000)
yours.modifiedBy = "乙"
var m = ProjectMerge.merge(base: base, ours: mine, theirs: yours)
check(m.project.segments[0].desc == "甲写的描述" && m.project.segments[0].size == "全景",
      "同一个镜头，两边改的是不同栏目，都保留")
check(m.project.segments[1].desc == "乙写的描述" && m.project.segments.count == 5, "对方新切的镜头和描述都进来了")
check(m.notes.isEmpty, "没有真冲突时不提示")

mine = base; yours = base
mine.segments[0].desc = "甲的说法"; mine.modifiedAt = Date(timeIntervalSince1970: 2000)
yours.segments[0].desc = "乙的说法"; yours.modifiedAt = Date(timeIntervalSince1970: 3000)
m = ProjectMerge.merge(base: base, ours: mine, theirs: yours)
check(m.project.segments[0].desc == "乙的说法" && m.notes.count == 1, "改到同一栏：留较晚的，并给出说明")

mine = base; yours = base
mine.mergeWithPrevious(id: base.segments[2].id); mine.modifiedAt = Date(timeIntervalSince1970: 2000)
yours.segments[1].note = "备注"; yours.modifiedAt = Date(timeIntervalSince1970: 3000)
m = ProjectMerge.merge(base: base, ours: mine, theirs: yours)
check(m.project.segments.count == 3 && m.project.segments[1].note == "备注", "一边合并镜头、一边改别的镜头，互不影响")

mine = base; yours = base
mine.video.fingerprint = "s1:abc"; mine.video.size = 5
m = ProjectMerge.merge(base: base, ours: mine, theirs: yours)
check(m.project.video.fingerprint == "s1:abc", "一台电脑绑定了片源，另一台跟着绑定")
yours.video.fingerprint = "s1:xyz"; yours.modifiedAt = Date(timeIntervalSince1970: 3000)
m = ProjectMerge.merge(base: base, ours: mine, theirs: yours)
check(m.notes.count == 1, "两台电脑绑了不同片源会提示")

mine = base; yours = base
mine.segments[1].desc = "只有甲写了"
m = ProjectMerge.merge(base: nil, ours: mine, theirs: yours)
check(m.project.segments.count == 4 && m.project.segments[1].desc == "只有甲写了" && m.notes.isEmpty,
      "没有共同版本时（各自导入的旧记录）按片段对上")

// MARK: 同步

section("同步（用本机的一个文件夹假装 GitHub）")
if !Git.isInstalled() {
    print("  （这台电脑没装 git，跳过同步测试）")
} else {
    let remote = tmp.appendingPathComponent("远端.git")
    _ = Command.run(Git.path, ["init", "--bare", "-b", "main", remote.path])
    func machine(_ name: String) -> (ProjectLibrary, SyncEngine) {
        let root = tmp.appendingPathComponent(name).appendingPathComponent("拉片工程")
        let engine = SyncEngine(root: root, deviceName: name)
        engine.backupDir = tmp.appendingPathComponent(name).appendingPathComponent("冲突备份")
        return (ProjectLibrary(root: root), engine)
    }
    let (libA, syncA) = machine("甲电脑")
    let (libB, syncB) = machine("乙电脑")

    var film = Project.new(title: "七武士", video: VideoRef(name: "七武士.mp4"), deviceName: "甲电脑")
    film.hardCut(at: 10, duration: D)
    film.hardCut(at: 20, duration: D)
    let entryA = try libA.add(film)

    var r = syncA.sync(message: "第一次")
    check(r.state == .localOnly && r.report.committed, "没设置同步时只记本机历史")
    try syncA.setRemote(remote.path)
    r = syncA.sync(message: "上传")
    check(r.state == .synced && r.report.pushed, "甲电脑上传", "\(r)")

    try syncB.setRemote(remote.path)
    r = syncB.sync(message: "下载")
    check(r.state == .synced && r.report.pulled && r.report.changedPaths.contains("七武士/工程.json"),
          "乙电脑下载到工程", "\(r)")
    var entriesB = libB.list().entries
    check(entriesB.count == 1 && entriesB[0].project == entryA.project, "乙电脑上的工程和甲电脑一模一样")

    r = syncB.sync(message: "再同步")
    check(r.state == .synced && !r.report.pushed && !r.report.pulled && !r.report.committed, "没改动时同步什么都不做")

    // 乙改、甲拉
    var onB = entriesB[0].project
    onB.segments[0].desc = "乙电脑写的"
    onB.modifiedAt = Date().addingTimeInterval(10)
    try libB.save(onB, in: entriesB[0].folder)
    r = syncB.sync(message: "乙改了描述")
    check(r.state == .synced && r.report.pushed, "乙电脑改完上传")
    r = syncA.sync(message: "甲同步")
    check(try r.report.pulled && libA.load(folder: entryA.folder).segments[0].desc == "乙电脑写的", "甲电脑拿到乙的改动")

    // 两边都改了同一个工程的不同地方
    var onA = try libA.load(folder: entryA.folder)
    onA.segments[1].size = "特写"
    onA.modifiedAt = Date().addingTimeInterval(20)
    try libA.save(onA, in: entryA.folder)
    onB = try libB.load(folder: entriesB[0].folder)
    onB.hardCut(at: 30, duration: D)
    onB.segments[0].sound = "风声"
    onB.modifiedAt = Date().addingTimeInterval(30)
    try libB.save(onB, in: entriesB[0].folder)
    r = syncA.sync(message: "甲改了景别")
    check(r.state == .synced && r.report.pushed, "甲先上传")
    r = syncB.sync(message: "乙切了一刀")
    check(r.state == .synced && r.report.pulled && r.report.pushed && r.report.notes.isEmpty, "乙后同步：自动合并并上传", "\(r)")
    let mergedB = try libB.load(folder: entriesB[0].folder)
    check(mergedB.segments.count == 4 && mergedB.segments[1].size == "特写" && mergedB.segments[0].sound == "风声"
          && mergedB.segments[0].desc == "乙电脑写的", "合并结果两边的改动都在")
    r = syncA.sync(message: "甲再同步")
    check((try libA.load(folder: entryA.folder)) == mergedB, "甲再同步后两台电脑一致")

    // 真冲突：同一栏
    onA = try libA.load(folder: entryA.folder)
    onA.segments[0].desc = "甲的版本"
    onA.modifiedAt = Date().addingTimeInterval(40)
    try libA.save(onA, in: entryA.folder)
    onB = try libB.load(folder: entriesB[0].folder)
    onB.segments[0].desc = "乙的版本"
    onB.modifiedAt = Date().addingTimeInterval(50)
    try libB.save(onB, in: entriesB[0].folder)
    _ = syncA.sync(message: "甲")
    r = syncB.sync(message: "乙")
    check(r.state == .synced && r.report.notes.count == 1, "改到同一栏：有说明", "\(r)")
    check((try libB.load(folder: entriesB[0].folder)).segments[0].desc == "乙的版本", "留较晚的那次修改")
    let backups = (try? fm.contentsOfDirectory(atPath: syncB.backupDir!.path)) ?? []
    check(backups.count == 2, "两边原样各留了一份备份", backups.joined(separator: ","))
    _ = syncA.sync(message: "甲")

    // 一边新建别的片子，一边删片子
    let another = try libA.add(Project.new(title: "罗生门", video: VideoRef(name: "罗生门.mp4"), deviceName: "甲电脑"))
    _ = syncA.sync(message: "新片子")
    r = syncB.sync(message: "乙")
    entriesB = libB.list().entries
    check(entriesB.count == 2, "新建的片子同步到另一台")
    try fm.removeItem(at: another.folder)
    _ = syncA.sync(message: "删片子")
    _ = syncB.sync(message: "乙")
    check(libB.list().entries.count == 1, "删掉的片子在另一台也消失")

    // 断网
    try syncB.setRemote(tmp.appendingPathComponent("不存在.git").path)
    let sevenB = libB.list().entries.first { $0.project.title == "七武士" }!
    onB = sevenB.project
    onB.segments[0].note = "断网时写的"
    onB.modifiedAt = Date().addingTimeInterval(60)
    try libB.save(onB, in: sevenB.folder)
    r = syncB.sync(message: "断网")
    if case .offline = r.state { check(r.report.committed, "连不上时改动先记在本机") } else { check(false, "连不上时改动先记在本机", "\(r)") }
    try syncB.setRemote(remote.path)
    check(syncB.hasUnpushed, "知道有改动还没上传")
    r = syncB.sync(message: "恢复")
    check(r.state == .synced && r.report.pushed, "网络恢复后补传")

    // 两台电脑各自先有了同一部片子（各自导入旧记录），之后才连上同步
    let remote2 = tmp.appendingPathComponent("远端2.git")
    _ = Command.run(Git.path, ["init", "--bare", "-b", "main", remote2.path])
    let (libC, syncC) = machine("丙电脑")
    let (libD, syncD) = machine("丁电脑")
    var legacyC = imported.project, legacyD = imported.project
    legacyC.segments[1].size = "中景"
    legacyD.segments[1].angle = "仰视"
    legacyD.modifiedAt = legacyC.modifiedAt.addingTimeInterval(5)
    _ = try libC.add(legacyC)
    _ = try libD.add(legacyD)
    try syncC.setRemote(remote2.path)
    try syncD.setRemote(remote2.path)
    _ = syncC.sync(message: "丙")
    r = syncD.sync(message: "丁")
    let mergedD = libD.list().entries
    check(r.state == .synced && mergedD.count == 1 && mergedD[0].project.segments[1].size == "中景"
          && mergedD[0].project.segments[1].angle == "仰视", "各自导入的同一部片子能合成一份", "\(r)")
}

// MARK: 工作目录

section("工作目录：一部片子一个文件夹、一个仓库")
do {
    let base = tmp.appendingPathComponent("工作目录")
    func folder(_ name: String, files: [String] = []) throws -> URL {
        let url = base.appendingPathComponent(name)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        for file in files { try Data("假装是影片".utf8).write(to: url.appendingPathComponent(file)) }
        return url
    }
    func areas(_ list: [WorkDir.Problem]) -> String {
        list.map { "\($0.area)" }.joined(separator: ",")
    }
    let address = "https://github.com/someone/seven-samurai"

    let none = try folder("空的")
    var look = WorkDir.look(at: none)
    check(look.exists && look.videos.isEmpty && !look.ready
          && WorkDir.problems(look, gitInstalled: true, remote: address) == [.noVideo], "空文件夹：缺影片")
    check(WorkDir.problems(look, gitInstalled: false, remote: "") == [.noVideo, .noGit, .noRemote]
          && areas(WorkDir.problems(look, gitInstalled: false, remote: "")) == "video,git,remote",
          "三样都缺时三样都说出来：影片、git、远程仓库")
    check(WorkDir.problems(look, gitInstalled: true, remote: "随便写的").contains(.badRemote), "地址看不懂也算没指定好")

    let one = try folder("一部", files: ["七武士.mp4", "字幕.srt", "说明.txt"])
    look = WorkDir.look(at: one)
    check(look.videos.map(\.lastPathComponent) == ["七武士.mp4"]
          && WorkDir.problems(look, gitInstalled: true, remote: address).isEmpty,
          "一个影片（旁边有别的小文件也行）：三关都过")
    check(WorkDir.problems(look, gitInstalled: true, remote: "") == [.noRemote], "没指定远程仓库：不行")
    check(WorkDir.problems(look, gitInstalled: false, remote: address) == [.noGit], "没有 git 环境：不行")

    let two = try folder("两部", files: ["上.mp4", "下.mov"])
    check(WorkDir.problems(WorkDir.look(at: two), gitInstalled: true, remote: address)
          == [.manyVideos(["上.mp4", "下.mov"])], "两个影片：说出是哪两个")
    let mkv = try folder("格式不对", files: ["片子.mkv"])
    check(WorkDir.problems(WorkDir.look(at: mkv), gitInstalled: true, remote: address)
          == [.wrongFormat(["片子.mkv"])], "只有 mkv：说清楚是格式放不了，不是没有影片")
    check(WorkDir.problems(WorkDir.look(at: base.appendingPathComponent("不存在")), gitInstalled: true, remote: address)
          == [.noFolder], "不是文件夹")
    check(WorkDir.Problem.manyVideos(["上.mp4", "下.mov"]).text.contains("上.mp4")
          && WorkDir.Problem.noGit.text.contains("xcode-select"), "问题说明里带着具体的东西")

    var bound = Project.new(title: "七武士", video: VideoRef(name: "七武士.mp4", duration: 100, fingerprint: "s1:aaa"), deviceName: "甲")
    check(WorkDir.sameFilm(bound, VideoRef(name: "改了名.mp4", duration: 100, fingerprint: "s1:aaa"))
          && !WorkDir.sameFilm(bound, VideoRef(name: "七武士.mp4", duration: 100, fingerprint: "s1:bbb")),
          "是不是同一部片子：看指纹，不看文件名")

    if !Git.isInstalled() {
        print("  （这台电脑没装 git，跳过要用到 git 的部分）")
    } else {
        func engine(_ root: URL, _ name: String) -> SyncEngine {
            let e = SyncEngine(root: root, deviceName: name)
            e.ignoreRules = WorkDir.ignoreRules
            e.backupDir = base.appendingPathComponent("冲突备份")
            return e
        }
        func tracked(_ root: URL) -> [String] {
            var g = Git(cwd: root)
            g.config = ["-c", "core.quotepath=false"]
            return g.run(["ls-files"]).text.split(separator: "\n").map(String.init).sorted()
        }
        let hub = base.appendingPathComponent("远程-七武士.git")
        _ = Command.run(Git.path, ["init", "--bare", "-b", "main", hub.path])
        let video = VideoRef(name: "七武士.mp4", size: 15, duration: 100, fingerprint: "s1:aaa")
        var fresh = Project.new(title: "七武士", video: video, deviceName: "甲电脑")

        // 甲电脑：空文件夹 + 影片 + 空的远程仓库
        let a = try folder("甲/七武士", files: ["七武士.mp4"])
        let engineA = engine(a, "甲电脑")
        var report = try engineA.setUp(remote: hub.path, fresh: fresh, video: video)
        look = WorkDir.look(at: a)
        check(report.source == .fresh && look.ready && look.remote == hub.path, "空文件夹建立成功：有工程、是仓库、连着远程")
        check(tracked(a) == [".gitattributes", ".gitignore", "工程.json"], "上传的只有工程文件，影片不上传", "\(tracked(a))")
        check(engineA.checkRemote() == .counts(ahead: 0, behind: 0), "刚建立完：和远程一样")
        let inner = try folder("甲/七武士/里面")
        check(WorkDir.look(at: inner).outerRepo != nil && WorkDir.look(at: a).outerRepo == nil, "仓库里面的文件夹认得出来")

        // 乙电脑：空文件夹 + 同一个影片 + 同一个远程仓库 → 把工程拿下来
        let b = try folder("乙/七武士", files: ["七武士.mp4"])
        let engineB = engine(b, "乙电脑")
        report = try engineB.setUp(remote: hub.path, fresh: Project.new(title: "不该用到", video: video, deviceName: "乙电脑"), video: video)
        check(report.source == .remote && report.project.id == fresh.id && report.project.title == "七武士",
              "第二台电脑：远程已经有这部片子，直接拿下来", "\(report.source)")

        // 甲电脑切了两刀并上传；乙电脑再打开时能看见远程有新提交
        var onA = try ProjectLibrary.decode(Data(contentsOf: a.appendingPathComponent("工程.json")))
        onA.hardCut(at: 10, duration: 100)
        onA.hardCut(at: 20, duration: 100)
        try ProjectLibrary.encode(onA).write(to: a.appendingPathComponent("工程.json"))
        _ = engineA.sync(message: "切了两刀")
        check(engineB.checkRemote() == .counts(ahead: 0, behind: 1), "乙电脑打开时：看得见远程多了 1 次提交", "\(engineB.checkRemote())")
        let pulled = engineB.sync(message: "打开")
        let onB = try ProjectLibrary.decode(Data(contentsOf: b.appendingPathComponent("工程.json")))
        check(pulled.state == .synced && pulled.report.pulled && onB.segments.count == onA.segments.count
              && engineB.checkRemote() == .counts(ahead: 0, behind: 0), "先同步下来，再看就没有新提交了")

        // 本机改了没上传：看得见本机多出来的
        var edited = onB
        edited.hardCut(at: 30, duration: 100)
        try ProjectLibrary.encode(edited).write(to: b.appendingPathComponent("工程.json"))
        _ = try engineB.commitLocal(message: "只记在本机")
        check(engineB.checkRemote() == .counts(ahead: 1, behind: 0), "本机有 1 次提交还没上传")
        _ = engineB.sync(message: "上传")

        // 别的影片 + 这个远程仓库：不建立，文件夹恢复原样
        let c = try folder("丙/另一部", files: ["另一部.mp4"])
        let otherVideo = VideoRef(name: "另一部.mp4", size: 15, duration: 50, fingerprint: "s1:zzz")
        var refused = ""
        do {
            _ = try engine(c, "丙电脑").setUp(remote: hub.path, fresh: Project.new(title: "另一部", video: otherVideo, deviceName: "丙电脑"), video: otherVideo)
        } catch {
            refused = error.localizedDescription
        }
        let leftovers = (try fm.contentsOfDirectory(atPath: c.path)).sorted()
        check(refused.contains("七武士") && refused.contains("另一个影片") && leftovers == ["另一部.mp4"],
              "远程仓库是别的片子的：说清楚，而且文件夹里什么都没留下", "\(refused) \(leftovers)")

        // 远程仓库的地址不存在：说连不上，文件夹恢复原样
        let d = try folder("丁/七武士", files: ["七武士.mp4"])
        var offline = ""
        do {
            _ = try engine(d, "丁电脑").setUp(remote: base.appendingPathComponent("没有这个仓库.git").path, fresh: fresh, video: video)
        } catch {
            offline = error.localizedDescription
        }
        let leftD = try fm.contentsOfDirectory(atPath: d.path)
        check(offline.contains("连不上远程仓库") && leftD == ["七武士.mp4"],
              "远程仓库连不上：说清楚，文件夹里什么都没留下", offline)

        // 文件夹里原来就有工程（从旧片库拿来的）：沿用它，传到空的远程仓库
        let hub2 = base.appendingPathComponent("远程-沿用.git")
        _ = Command.run(Git.path, ["init", "--bare", "-b", "main", hub2.path])
        let e = try folder("戊/七武士", files: ["七武士.mp4"])
        fresh.hardCut(at: 40, duration: 100)
        try ProjectLibrary.encode(fresh).write(to: e.appendingPathComponent("工程.json"))
        report = try engine(e, "戊电脑").setUp(remote: hub2.path, fresh: Project.new(title: "不该用到", video: video, deviceName: "戊电脑"), video: video)
        check(report.source == .local && report.project == fresh, "文件夹里原有的工程：沿用，不会被新建的盖掉")

        // 文件夹里原有的工程是别的影片的：不建立，原文件一个字不动
        let f = try folder("己/另一部", files: ["另一部.mp4"])
        let before = try ProjectLibrary.encode(fresh)
        try before.write(to: f.appendingPathComponent("工程.json"))
        var wrongLocal = ""
        do {
            _ = try engine(f, "己电脑").setUp(remote: hub2.path, fresh: fresh, video: otherVideo)
        } catch {
            wrongLocal = error.localizedDescription
        }
        let afterF = try Data(contentsOf: f.appendingPathComponent("工程.json"))
        check(wrongLocal.contains("工程.json") && afterF == before
              && !fm.fileExists(atPath: f.appendingPathComponent(".git").path),
              "文件夹里的工程和影片对不上：说清楚，原文件不动", wrongLocal)

        // 两台电脑各自从旧片库带来同一部片子的工程：建立时合并
        bound.hardCut(at: 10, duration: 100)
        var boundB = bound
        bound.segments[1].size = "中景"
        boundB.segments[1].angle = "仰视"
        let hub3 = base.appendingPathComponent("远程-合并.git")
        _ = Command.run(Git.path, ["init", "--bare", "-b", "main", hub3.path])
        let g1 = try folder("庚/七武士", files: ["七武士.mp4"])
        let g2 = try folder("辛/七武士", files: ["七武士.mp4"])
        try ProjectLibrary.encode(bound).write(to: g1.appendingPathComponent("工程.json"))
        try ProjectLibrary.encode(boundB).write(to: g2.appendingPathComponent("工程.json"))
        _ = try engine(g1, "庚电脑").setUp(remote: hub3.path, fresh: bound, video: bound.video)
        report = try engine(g2, "辛电脑").setUp(remote: hub3.path, fresh: boundB, video: bound.video)
        check(report.source == .merged && report.project.segments[1].size == "中景" && report.project.segments[1].angle == "仰视",
              "两边都有这部片子的工程：建立时合成一份", "\(report.source)")
    }
}

// MARK: 地址和导出

section("仓库地址和导出")
check(CommandOutput.pick(from: "git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.\n").contains("Permission denied")
      && CommandOutput.pick(from: "ERROR: Repository not found.\nfatal: Could not read from remote repository.\n\nPlease make sure\nand the repository exists.") == "ERROR: Repository not found."
      && CommandOutput.pick(from: "fatal: Could not read from remote repository.\n\nPlease make sure\nand the repository exists.") == "fatal: Could not read from remote repository.",
      "报错里挑最说明问题的那一行：没权限、找不到仓库，排在笼统的前面")
let c1 = RemoteAddress.candidates(for: " https://github.com/someone/lapian-projects/ ")
check(c1.map(\.url) == ["https://github.com/someone/lapian-projects.git", "git@github.com:someone/lapian-projects.git",
                        "ssh://git@ssh.github.com:443/someone/lapian-projects.git"], "网页地址能整理出三种连接方式")
check(RemoteAddress.candidates(for: "git@github.com:someone/x.git").count == 3, "SSH 地址也认")
check(RemoteAddress.deployKeyPage(for: "https://github.com/someone/x")?.absoluteString
      == "https://github.com/someone/x/settings/keys/new", "找得到添加钥匙的页面")
check(RemoteAddress.candidates(for: "随便写的").isEmpty, "乱写的地址不认")
var exp = Project.new(title: "导出", video: VideoRef(name: "x.mp4"), deviceName: "甲")
exp.hardCut(at: 5, duration: 100); exp.hardCut(at: 9, duration: 100)
exp.segments[0].desc = "有,逗号 和\"引号\"\n还有换行"
exp.groupScene(ids: [exp.segments[0].id, exp.segments[1].id])
let csv = String(decoding: Export.csv(project: exp, duration: 100, fps: 24).dropFirst(3), as: UTF8.self)
check(csv.contains("\"有,逗号 和\"\"引号\"\"\n还有换行\"") && csv.contains("1-2") && !csv.contains("未闭合"), "导出的表格内容正确")
check(Timecode.frames(3.9999999, fps: 24) == "00:00:04:00" && Timecode.frames(4.0, fps: 24) == "00:00:04:00"
      && Timecode.frames(3.9584, fps: 24) == "00:00:03:23" && Timecode.frames(0.9999, fps: 23.976) == "00:00:00:23"
      && Timecode.frames(59.99999999, fps: 25) == "00:01:00:00",
      "帧号：差一丁点到整秒的，算下一秒的第 0 帧")
check(Timecode.frames(3597.5, fps: 24) == "00:59:57:12" && Timecode.clock(2830.2) == "47:10"
      && Timecode.length(7.84) == "7.8 秒", "时间写法")

// 独立帧：只框住一帧的闭合片段不是镜头
section("独立帧（一帧算 1 秒）")
var solo = Project.new(title: "独立帧", video: VideoRef(name: "x.mp4", duration: 100, frame: 1), deviceName: "甲")
solo.cut(at: 10, facing: .left, duration: 100)     // ] 落在第 9 帧后面
solo.cut(at: 10, facing: .right, duration: 100)    // [ 落在第 10 帧前面
solo.cut(at: 11, facing: .left, duration: 100)     // ] 落在第 10 帧后面：第 10 帧被单独框起来
check(solo.segments.map(\.kind) == [.shot, .single, .uncut], "只框住一帧的片段是独立帧，不是镜头",
      "\(solo.segments.map(\.kind))")
let soloLayout = solo.layout(duration: 100)
check(soloLayout.segments.map(\.label) == ["镜头 1", "独立帧", "未闭合"] && soloLayout.segments[1].single
      && !soloLayout.segments[0].single && soloLayout.scenes[0].shotCount == 1, "独立帧不占镜头的编号，也不算进镜头数")
let soloID = solo.segments[1].id
solo.setKind(id: soloID, kind: .shot)
check(solo.segments[1].kind == .single && SegmentKind.selectable(for: .closed, single: true) == [.single, .transition, .title, .blank],
      "独立帧不能改成镜头，可以改成转场、片头片尾、字幕或黑场")
solo.setKind(id: soloID, kind: .blank)
solo.normalize()
check(solo.segments[1].kind == .blank, "独立帧改成别的类型以后，整理时不会被改回去")
solo.setKind(id: soloID, kind: .single)
solo.removeKnife(at: 11, facing: .left)
check(solo.segments.map(\.kind) == [.shot, .shot], "去掉后面那把 ]：独立帧没有了，这一段一直连到片尾那一刀，是个镜头",
      "\(solo.segments.map(\.kind))")
solo.cut(at: 13, facing: .left, duration: 100)
check(solo.segments.map(\.kind) == [.shot, .shot, .uncut], "框住的不止一帧：是镜头", "\(solo.segments.map(\.kind))")
solo.cut(at: 13, facing: .right, duration: 100)
solo.cut(at: 14, facing: .left, duration: 100)
let soloData = try ProjectLibrary.encode(solo)
let soloBack = try ProjectLibrary.decode(soloData)
check(soloBack == solo && soloBack.video.frame == 1 && soloBack.segments[2].kind == .single, "独立帧和一帧多长存盘再读回来一样")
var unknown = Project.new(title: "没配片源", video: VideoRef(name: "x.mp4", duration: 100), deviceName: "甲")
unknown.cut(at: 10, facing: .left, duration: 100)
unknown.cut(at: 10, facing: .right, duration: 100)
unknown.cut(at: 11, facing: .left, duration: 100)
check(unknown.segments.map(\.kind) == [.shot, .shot, .uncut], "不知道一帧多长的时候不乱认，先当镜头")
unknown.video.frame = 1
unknown.normalize()
check(unknown.segments.map(\.kind) == [.shot, .single, .uncut], "配上片源、知道一帧多长以后，再认出独立帧")
var twoMacs = unknown
twoMacs.video.frame = nil
let frameMerge = ProjectMerge.merge(base: nil, ours: twoMacs, theirs: unknown)
check(frameMerge.project.video.frame == 1 && frameMerge.notes.isEmpty, "两台电脑合并：一边记了一帧多长，合并后还在，不算换了片源")

// 没配上的刀：它护着的那一段没闭合
section("没配上的刀")
var lone = Project.new(title: "没配上", video: VideoRef(name: "x.mp4", duration: 100, frame: 1), deviceName: "甲")
check(lone.unpaired(duration: 100) == [false, false], "刚开始只有片头片尾两刀，是配好的一对")
lone.cut(at: 20, facing: .right, duration: 100)                 // [ 0 … [ 20 … ] 100
check(lone.unpaired(duration: 100) == [true, false, false], "片头的 [ 后面又来一把 [：片头那把没配上，新的这把和片尾配上了",
      "\(lone.unpaired(duration: 100))")
lone.cut(at: 20, facing: .left, duration: 100)                  // 硬切 ][
check(lone.unpaired(duration: 100) == [false, false, false, false], "补上 ]，成了硬切：四把刀都配上了")
lone.cut(at: 40, facing: .left, duration: 100)                  // [20 … ]40 … ]100
check(lone.unpaired(duration: 100) == [false, false, false, false, true], "] 后面又是 ]：后面那把（片尾）前面没有 [，没配上",
      "\(lone.unpaired(duration: 100))")
lone.cut(at: 60, facing: .left, duration: 100)                  // ]40 … ]60 … ]100
let loneKnives = lone.knives(duration: 100)
check(lone.unpaired(duration: 100) == [false, false, false, false, true, true]
      && loneKnives.map { lone.isUnpaired($0, duration: 100) } == lone.unpaired(duration: 100),
      "连着三把 ]：后两把都没配上；一把一把问和一起问，答案一样", "\(lone.unpaired(duration: 100))")
check(!lone.isUnpaired(Knife(t: 50, facing: .left), duration: 100), "没有刀的地方不算")

// 英文界面：换的只是写法，工程里存的东西不变
section("英文界面")
Lang.english = true
let enLayout = exp.layout(duration: 100)
check(enLayout.segments.first?.label == "1-1" && SegmentKind.gap.label == "Gap" && SegmentKind.uncut.label == "Open"
      && SegmentKind.shot.label == "Shot", "片段的叫法换成英文")
check(enLayout.scenes.first?.name == "Scene 1" && Timecode.length(7.84) == "7.8s" && Timecode.length(72) == "1m 12s"
      && Timecode.length(7380) == "2h 3m", "场的叫法和时长的写法换成英文")
exp.segments[0].size = "特写"
exp.segments[0].move = "我自己写的词"
let enCSV = String(decoding: Export.csv(project: exp, duration: 100, fps: 24).dropFirst(3), as: UTF8.self)
check(enCSV.hasPrefix("Act,Scene,Scene title,Shot,ID,Type,") && enCSV.contains(",CU,") && enCSV.contains("我自己写的词")
      && exp.segments[0].size == "特写", "导出的表格换成英文，常用的词换成英文，自己写的词和存的数据不动")
check(Terms.shown("大远景") == "ELS" && Terms.full("大远景") == "Extreme long shot" && Terms.shown("别的") == "别的",
      "景别这些词的英文写法")
Lang.english = false
check(Terms.shown("大远景") == "大远景" && Terms.full("大远景") == nil && SegmentKind.gap.label == "间隔"
      && Timecode.length(7.84) == "7.8 秒" && Export.columns.first == "幕", "换回中文，一切照旧")

// 镜头里的过渡：一栏里按先后接起来的几个词
section("镜头里的过渡")
let sizes = ["大远景", "远景", "全景", "中景", "中近景", "近景", "特写", "大特写"]
check(Chain.stages("全景→近景") == ["全景", "近景"] && Chain.stages("全景") == ["全景"] && Chain.stages("").isEmpty
      && Chain.stages(" 全景 → 近景 →") == ["全景", "近景"], "拆成一段一段；只有一个词的还是它自己")
check(Chain.join(["全景", "全景", "近景"]) == "全景→近景" && Chain.join(["近景", "远景", "近景"]) == "近景→远景→近景"
      && Chain.join(["全景"]) == "全景" && Chain.join([]) == "", "挨着的两段一样就并掉；隔着的不并")
check(Chain.pick("", "全景", then: false) == "全景" && Chain.pick("全景", "近景", then: false) == "近景"
      && Chain.pick("全景", "全景", then: false) == "", "只有一个答案的时候和以前一样：点一下选，换一个，再点取消")
check(Chain.pick("全景", "近景", then: true) == "全景→近景" && Chain.pick("全景→近景", "远景", then: true) == "全景→近景→远景"
      && Chain.pick("近景→远景", "近景", then: true) == "近景→远景→近景" && Chain.pick("全景", "全景", then: true) == "全景"
      && Chain.pick("", "全景", then: true) == "全景", "往后接一段；可以接三段；接一个一样的等于没接")
check(Chain.pick("全景→近景", "特写", then: false) == "全景→特写" && Chain.pick("全景→近景", "近景", then: false) == "全景"
      && Chain.pick("全景→近景", "全景", then: false) == "全景", "有过渡的时候，平时点的是最后一段：换掉它，或者去掉它")
check(Chain.remove("近景→远景→近景", at: 1) == "近景" && Chain.remove("全景→近景", at: 0) == "近景"
      && Chain.remove("全景→近景", at: 5) == "全景→近景" && Chain.remove("全景", at: 0) == "", "去掉中间一段；两头一样就并成一段")
let withBeyond = sizes + [Chain.beyond]
check(Chain.cycle("", options: withBeyond, backward: false) == "大远景" && Chain.cycle("大特写", options: withBeyond, backward: false) == Chain.beyond
      && Chain.cycle(Chain.beyond, options: withBeyond, backward: false) == "" && Chain.cycle("", options: withBeyond, backward: true) == Chain.beyond
      && Chain.cycle("我手写的", options: withBeyond, backward: false) == "大远景", "按键轮着换：词表走完是「说不清」，再往后是空")
check(Chain.cycle("全景→中景", options: withBeyond, backward: false) == "全景→中近景"
      && Chain.cycle("全景→中景", options: withBeyond, backward: true) == "全景→远景"
      && Chain.cycle("全景→\(Chain.beyond)", options: withBeyond, backward: false) == "全景→大远景"
      && Chain.cycle("全景→大远景", options: withBeyond, backward: true) == "全景→\(Chain.beyond)",
      "后面接上去的那一段轮着换：跳过和前一段一样的词，也不会轮到空")
check(Chain.extend("全景", options: sizes) == "全景→中景" && Chain.extend("大特写", options: sizes) == "大特写→大远景"
      && Chain.extend("", options: sizes) == "" && Chain.extend(Chain.beyond, options: sizes) == "\(Chain.beyond)→大远景"
      && Chain.retract("全景→近景→特写") == "全景→近景" && Chain.retract("全景") == "全景", "按键往后接一段、退一段；空的接不了，只剩一段退不了")
var flow = Project.new(title: "过渡", video: VideoRef(name: "x.mp4"), deviceName: "甲")
flow.cut(at: 10, facing: .left, duration: 100)
flow.segments[0].size = "全景→近景"
flow.segments[0].angle = Chain.beyond
flow.segments[0].move = "固定→\(Chain.beyond)"
let flowBack = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(flow))
check(flowBack.segments[0].size == "全景→近景" && flowBack.segments[0].angle == "无法描述", "存进工程再读回来，一字不差")
let flowCSV = String(decoding: Export.csv(project: flow, duration: 100, fps: 24).dropFirst(3), as: UTF8.self)
check(flowCSV.contains(",全景→近景,∿,固定→∿,") && Terms.chain("全景→近景", spaced: true) == "全景 → 近景" && Terms.chain("") == "",
      "导出的表格里：过渡写成「全景→近景」，说不清的写成那个记号", flowCSV)
Lang.english = true
let flowEN = String(decoding: Export.csv(project: flow, duration: 100, fps: 24).dropFirst(3), as: UTF8.self)
check(flowEN.contains(",FS→MCU,∿,Static→∿,") && Terms.shown(Chain.beyond) == "∿" && Terms.full(Chain.beyond) != nil,
      "英文版：每一段各自换成英文，记号不变", flowEN)
Lang.english = false

// MARK: 本地使用和工作文件

section("本地使用：不碰 git，只看影片")
do {
    let base = tmp.appendingPathComponent("本地使用")
    func folder(_ name: String, files: [String] = []) throws -> URL {
        let url = base.appendingPathComponent(name)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        for file in files { try Data("假装是影片".utf8).write(to: url.appendingPathComponent(file)) }
        return url
    }
    let good = WorkDir.look(at: try folder("好的", files: ["七武士.mp4"]), gitInstalled: false)
    check(WorkDir.problems(good, gitInstalled: false, remote: "", mode: .local).isEmpty,
          "有一个影片就行：没有 git、没有远程仓库都不算问题")
    check(WorkDir.problems(good, gitInstalled: false, remote: "").map(\.area).count == 2,
          "同一个文件夹换成联网同步：git 和远程仓库两样都缺")
    let empty = WorkDir.look(at: try folder("空的"), gitInstalled: false)
    check(WorkDir.problems(empty, gitInstalled: false, remote: "", mode: .local) == [.noVideo], "没有影片：照样不行")
    let many = WorkDir.look(at: try folder("两个", files: ["a.mp4", "b.mov"]), gitInstalled: false)
    check(WorkDir.problems(many, gitInstalled: false, remote: "", mode: .local) == [.manyVideos(["a.mp4", "b.mov"])],
          "两个影片：照样不行")
    let wrong = WorkDir.look(at: try folder("格式", files: ["a.mkv"]), gitInstalled: false)
    check(WorkDir.problems(wrong, gitInstalled: false, remote: "", mode: .local) == [.wrongFormat(["a.mkv"])],
          "放不了的格式：照样不行")
    var inside = good
    inside.outerRepo = "/别人的仓库"
    check(WorkDir.problems(inside, gitInstalled: true, remote: "", mode: .local).isEmpty
          && WorkDir.problems(inside, gitInstalled: true, remote: "https://github.com/a/b").contains(.insideRepo("/别人的仓库")),
          "在别的仓库里面：本地使用不管这个，联网同步才管")
    check(UseMode(rawValue: "local") == .local && UseMode(rawValue: "online") == .online && UseMode(rawValue: "") == nil,
          "使用方式记成 local / online；没记过就是还没选")
}

section("工作文件：导出、导入（覆盖）")
do {
    let film = VideoRef(name: "七武士.mp4", size: 1000, duration: 100, fingerprint: "sf1:aaa", frame: 1)
    var mine = Project.new(title: "七武士", video: film, deviceName: "甲")
    mine.hardCut(at: 10, duration: 100)
    mine.segments[0].size = "全景"
    mine.modifiedAt = Date(timeIntervalSince1970: 2000)
    mine.normalize()

    // 另一台电脑：同一个影片文件（文件名改过），自己切了别的
    var theirsVideo = film
    theirsVideo.name = "Seven Samurai.mp4"
    var theirs = Project.new(title: "Seven Samurai", video: theirsVideo, deviceName: "乙")
    theirs.hardCut(at: 30, duration: 100); theirs.hardCut(at: 60, duration: 100)
    theirs.segments[1].angle = "俯视→仰视"
    theirs.marks = [Mark(t: 40, text: "抬头")]
    theirs.modifiedAt = Date(timeIntervalSince1970: 3000)
    theirs.normalize()

    let data = try WorkFile.data(for: theirs)
    let read = try WorkFile.read(data)
    let plain = try ProjectLibrary.encode(theirs)
    check(read == theirs && data == plain, "工作文件就是工程的一份：导出再读回来一模一样")
    check(WorkFile.isWorkFile(URL(fileURLWithPath: "/x/七武士.cutcut")) && WorkFile.isWorkFile(URL(fileURLWithPath: "/x/A.CUTCUT"))
          && !WorkFile.isWorkFile(URL(fileURLWithPath: "/x/工程.json")) && !WorkFile.isWorkFile(URL(fileURLWithPath: "/x/七武士.mp4")),
          "认工作文件看扩展名 cutcut")
    func readError(_ data: Data) -> WorkFile.ReadError? {
        switch Result(catching: { try WorkFile.read(data) }) {
        case .success: return nil
        case .failure(let error): return error as? WorkFile.ReadError
        }
    }
    check(readError(Data("随便什么".utf8)) == .unreadable && readError(Data("{\"a\":1}".utf8)) == .unreadable,
          "不是工作文件：说读不懂，不会导入")
    var future = String(decoding: data, as: UTF8.self)
    future = future.replacingOccurrences(of: "\"format\" : \(Project.currentFormat)", with: "\"format\" : 99")
    check(readError(Data(future.utf8)) == .newer, "更新版本导出的：说要先更新")

    check(WorkFile.judge(incoming: theirs, current: mine) == .ready(older: false), "同一个影片、内容不同：可以导入")
    check(WorkFile.judge(incoming: mine, current: theirs) == .ready(older: true), "工作文件比现在的内容旧：可以导入，但要提醒")
    let next = WorkFile.adopted(theirs, over: mine)
    check(next.segments == theirs.segments && next.marks == theirs.marks && next.title == "Seven Samurai"
          && next.modifiedBy == "乙" && next.modifiedAt == theirs.modifiedAt,
          "导入是覆盖：切点、标记、片名、谁改的，全换成工作文件里的")
    check(next.id == mine.id && next.video == mine.video && next.id != theirs.id,
          "这个工作目录是哪一个、认的是哪个影片文件，不变")
    check(WorkFile.judge(incoming: theirs, current: next) == .identical, "导入过了再导同一个：内容一样，不用导入")
    check(WorkFile.adopted(mine, over: next).segments == mine.segments, "把备份导回来：回到导入前的样子")

    var other = theirs
    other.video.fingerprint = "sf1:bbb"
    check(WorkFile.judge(incoming: other, current: mine) == .otherFilm, "照着另一个影片做的（指纹不一样）：不能导入")
    var hashed = theirs, hashedMine = mine
    hashed.video.fullHash = "111"
    hashedMine.video.fullHash = "222"
    check(WorkFile.judge(incoming: hashed, current: hashedMine) == .otherFilm
          && WorkFile.judge(incoming: hashed, current: mine) == .ready(older: false),
          "两边都做过完整校验而结果不一样：不能导入；只有一边做过的不拦")
    var legacy = theirs
    legacy.video = VideoRef(name: "旧的.mp4", duration: 100.4)
    check(WorkFile.judge(incoming: legacy, current: mine) == .ready(older: false), "没认过影片的旧工程：时长对得上就可以导入")
    legacy.video.duration = 130
    check(WorkFile.judge(incoming: legacy, current: mine) == .otherFilm, "时长差得多：不能导入")

    let stamp = WorkFile.backupName(title: "七武士/导演版", at: Date(timeIntervalSince1970: 0))
    check(stamp.hasPrefix("七武士-导演版 ") && stamp.hasSuffix(".cutcut") && !stamp.contains("/") && !stamp.contains(":"),
          "备份的名字：片名加时间，本身也是工作文件", stamp)
}

print("\n通过 \(passed) 项，失败 \(failed) 项")
exit(failed == 0 ? 0 : 1)
