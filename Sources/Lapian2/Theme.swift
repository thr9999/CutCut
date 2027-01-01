import AppKit
import LapianCore
import SwiftUI

/// 颜色和字号。整个应用是暗色的，画面最亮，其他都退后。
enum Theme {
    static let bg = Color(red: 0.055, green: 0.055, blue: 0.063)
    static let panel = Color(red: 0.086, green: 0.086, blue: 0.098)
    static let field = Color.white.opacity(0.055)
    static let line = Color.white.opacity(0.07)
    static let text = Color.white.opacity(0.92)
    static let dim = Color.white.opacity(0.52)
    static let faint = Color.white.opacity(0.28)
    static let accent = Color(red: 0.98, green: 0.72, blue: 0.26)   // 暖黄，像放映机的灯
    static let warn = Color(red: 1.0, green: 0.45, blue: 0.38)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// 常用的说法，点一下或者按键切换。不用打字：归不进这些词的，选那个「说不清」的记号（Chain.beyond）。
enum Presets {
    static let size = ["大远景", "远景", "全景", "中景", "中近景", "近景", "特写", "大特写"]
    static let angle = ["平视", "俯视", "仰视", "鸟瞰", "倾斜", "主观", "过肩"]
    static let move = ["固定", "推", "拉", "摇", "移", "跟", "升降", "手持", "变焦", "甩"]
    static let entry = ["切", "叠化", "淡入", "淡出", "划", "黑场", "匹配剪辑"]
    // 上面这些是存进工程里的词，不随界面语言变；界面上怎么写见 Terms.shown。
}

/// 标记里点选的四栏。
enum Aspect: String, CaseIterable {
    case size, angle, move, entry

    var path: WritableKeyPath<Segment, String> {
        switch self {
        case .size: return \.size
        case .angle: return \.angle
        case .move: return \.move
        case .entry: return \.entry
        }
    }

    var options: [String] {
        switch self {
        case .size: return Presets.size
        case .angle: return Presets.angle
        case .move: return Presets.move
        case .entry: return Presets.entry
        }
    }

    /// 一个镜头里会不会变。景别、角度、运镜会（全景→近景）；进入方式说的是镜头怎么开始，只有一次。
    var flows: Bool { self != .entry }

    var title: String {
        switch self {
        case .size: return L("景别", "Size")
        case .angle: return L("角度", "Angle")
        case .move: return L("运镜", "Movement")
        case .entry: return L("进入方式", "Transition in")
        }
    }

    /// 轮着换的那个键，和它的键码。
    var key: String { ["Q", "W", "E", "R"][Aspect.allCases.firstIndex(of: self) ?? 0] }
    var code: UInt16 { [12, 13, 14, 15][Aspect.allCases.firstIndex(of: self) ?? 0] }
}

enum Focus {
    /// 离开输入框，让键盘回到快捷键。
    @MainActor static func clear() {
        (Input.mainWindow ?? NSApp.keyWindow)?.makeFirstResponder(nil)
    }

    /// 光标进了输入框之后挪到文字末尾：接着写，而不是一打字就把原来的全换掉。
    @MainActor static func caretToEnd() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let editor = (Input.mainWindow ?? NSApp.keyWindow)?.firstResponder as? NSTextView else { return }
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        }
    }
}

extension Timecode {
    /// 一个片段内部的时间：0:03.12（分:秒.百分秒）
    static func inner(_ seconds: Double) -> String {
        let t = max(0, seconds)
        let whole = Int(t.rounded(.down))
        let hundredths = Int(((t - Double(whole)) * 100).rounded(.down))
        return String(format: "%d:%02d.%02d", whole / 60, whole % 60, hundredths)
    }
}

/// 键帽：提示里用。前面可以带一个小箭头：往下是「按住这个键」，往上是「松开这个键」。
struct KeyCap: View {
    enum Press { case tap, hold, release }
    let text: String
    let press: Press
    init(_ text: String, _ press: Press = .tap) {
        self.text = text
        self.press = press
    }

    var body: some View {
        HStack(spacing: 2) {
            if press != .tap {
                Image(systemName: press == .hold ? "arrow.down.to.line" : "arrow.up.to.line")
                    .font(.system(size: 7.5, weight: .bold))
            }
            Text(text).font(.system(size: 10, weight: .medium, design: .rounded))
        }
        .foregroundStyle(Theme.dim)
        .padding(.horizontal, 5)
        .frame(minWidth: text == "␣" ? 38 : 18, minHeight: 17)      // 空格键画得长一些，像键盘上那样
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// 一条按键提示：键帽，后面跟一个小图标或者一两个字符，代替一句话的说明。
/// 鼠标在上面停一下，会用完整的话说它是做什么的。
struct Hint: Identifiable {
    var lead: String?                   // 键帽前面的小图标（比如触控板的手势）
    var keys: [String] = []             // 键帽上的字
    var press = KeyCap.Press.tap        // 第一个键是轻点、按住还是松开
    var icons: [String] = []            // 说明用的系统图标
    var text: String?                   // 没有合适的图标时，用很短的字符（比如 1s、] [）
    let tip: String                     // 完整的说法
    var id: String { tip }
}

struct HintView: View {
    let hint: Hint

    var body: some View {
        HStack(spacing: 5) {
            if let lead = hint.lead {
                Image(systemName: lead).font(.system(size: 11)).foregroundStyle(Theme.faint)
            }
            ForEach(Array(hint.keys.enumerated()), id: \.offset) { index, key in
                KeyCap(key, index == 0 ? hint.press : .tap)
            }
            ForEach(hint.icons, id: \.self) { icon in
                Image(systemName: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
            }
            if let text = hint.text {
                Text(text).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(Theme.dim)
            }
        }
        .fixedSize()
        .contentShape(Rectangle())
        .help(hint.tip)
    }
}

/// 提示里反复用到的那几个图标，全应用用同一套：一个图标只代表一件事。
enum Glyph {
    static let play = "playpause.fill"              // 播放 / 暂停
    static let cut = "scissors"                     // 落刀
    static let undo = "arrow.uturn.backward"        // 去掉、撤回
    static let frames = "rectangle.split.3x1"       // 一排前后帧
    static let shot = "film"                        // 一个镜头 / 片段
    static let scene = "rectangle.3.group"          // 一场
    static let write = "square.and.pencil"          // 写字
    static let zoom = "magnifyingglass"             // 进度条长短
    static let size = "arrow.up.left.and.arrow.down.right"   // 大小
    static let click = "cursorarrow"                // 鼠标点
    static let swipe = "hand.draw"                  // 触控板上滑
    static let cycle = "arrow.triangle.2.circlepath" // 轮着换
    static let all = "keyboard"                     // 全部快捷键
    static let cancel = "xmark"                     // 不要了
    static let previous = "arrow.left.to.line"      // 上一个切点
    static let next = "arrow.right.to.line"         // 下一个切点
    static let list = "list.bullet"                 // 一场一场地走
    static let library = "clock.arrow.circlepath"   // 最近的工作目录
    static let folder = "folder"                    // 打开工作目录
    static let more = "plus"                        // 多选一个
    static let local = "internaldrive"              // 本地使用：只在这台电脑上
    static let online = "arrow.triangle.2.circlepath.icloud"   // 联网同步
}

/// 片子里某个时间的小图。
struct Thumb: View {
    let app: AppState
    let time: Double
    @State private var image: NSImage?

    var body: some View {
        Color.white.opacity(0.04)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: key) {
                image = app.thumbs.cached(time)
                if image == nil, app.hasVideo { image = await app.thumbs.load(time) }
            }
    }

    private var key: String { "\(app.hasVideo)|\(String(format: "%.2f", time))" }
}

extension SegmentInfo {
    /// 取小图的时间：离开头一点，躲开叠化。
    var thumbTime: Double { start + min(duration / 2, 1) }
}

/// 一行排不下就换行。
struct Flow: SwiftUI.Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width == .infinity ? widest : width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// 记住主窗口是哪一个。
struct WindowFinder: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { Input.mainWindow = window }
        }
    }

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ nsView: Finder, context: Context) {}
}

/// 在界面里圈出一块区域（见 ZoneView）。
struct Zone: NSViewRepresentable {
    let kind: ZoneView.Kind
    var tag: String?            // 给这块区域起个名字（自检时用来找到它）
    func makeNSView(context: Context) -> ZoneView { ZoneView(kind: kind, label: tag) }
    func updateNSView(_ nsView: ZoneView, context: Context) { nsView.label = tag }
}
