import LapianCore
import SwiftUI

/// ② 标记：一次只看一个片段。画面、进度条都只属于这一个片段。
struct AnnotateWorkspace: View {
    let app: AppState

    var body: some View {
        if let info = app.currentInfo, info.seg.kind != .uncut {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    StageView(app: app)
                    ScopedTransport(app: app, start: info.start, end: info.end,
                                    marks: app.marks(in: info).map(\.t))
                    Filmstrip(app: app)
                }
                .overlay(alignment: .bottom) {
                    if app.stripShown { FrameStrip(app: app) }
                }
                Rectangle().fill(Theme.line).frame(width: 1)
                Inspector(app: app, info: info)
                    .frame(width: 348)
                    .background(Theme.panel)
            }
        } else {
            EmptyHint(title: L("还没有闭合的片段", "No closed segments yet"),
                      detail: L("先到「拆分」里落几刀，再回来一个一个看。按 1 去拆分。", "Make some cuts in Split first, then come back and go through them. Press 1 for Split."))
        }
    }
}

/// 底下的一排片段。↑ ↓ 换上一个 / 下一个，也可以点。
private struct Filmstrip: View {
    let app: AppState

    var body: some View {
        let list = app.workable
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(list) { info in
                        FilmCell(app: app, info: info, current: info.id == app.currentID)
                            .id(info.id)
                            .onTapGesture { app.select(info.id) }
                    }
                }
                .padding(.horizontal, 20)
            }
            .onChange(of: app.currentID) { _, id in
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id, anchor: .center) }
            }
            .onAppear { proxy.scrollTo(app.currentID, anchor: .center) }
        }
        .frame(height: 92)
        .background(Zone(kind: .pass))
    }
}

private struct FilmCell: View {
    let app: AppState
    let info: SegmentInfo
    let current: Bool

    var body: some View {
        VStack(spacing: 4) {
            Thumb(app: app, time: info.thumbTime)
                .frame(width: 104, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(current ? Theme.accent : Color.clear, lineWidth: 2))
                .overlay(alignment: .topTrailing) {
                    // 写过东西的片段，右上角有个小点
                    if info.seg.hasContent {
                        Circle().fill(Theme.accent).frame(width: 5, height: 5).padding(5)
                    }
                }
            Text(info.label)
                .font(.system(size: 10, weight: current ? .semibold : .regular))
                .foregroundStyle(current ? Theme.text : Theme.dim)
                .lineLimit(1)
        }
        .opacity(current ? 1 : 0.6)
        .contentShape(Rectangle())
    }
}

/// 右边：这个片段的全部信息。
private struct Inspector: View {
    let app: AppState
    let info: SegmentInfo

    enum Field: Hashable {
        case desc, sound, note
        case mark(String)
    }

    @FocusState private var focus: Field?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                ChoiceRow(title: L("类型", "Type"), key: "T", options: SegmentKind.selectable(for: info.seg.state, single: info.single).map(\.label),
                          value: info.seg.kind.label, custom: false) { label in
                    if let kind = SegmentKind.selectable(for: info.seg.state, single: info.single).first(where: { $0.label == label }) {
                        app.setKind(info.id, kind)
                    }
                }
                if info.seg.kind == .shot {
                    choice(L("景别", "Size"), "Q", Presets.size, \.size)
                    choice(L("角度", "Angle"), "W", Presets.angle, \.angle)
                    choice(L("运镜", "Movement"), "E", Presets.move, \.move)
                    choice(L("进入方式", "Transition in"), "R", Presets.entry, \.entry)
                }
                block(L("描述", "Description"), "↩", \.desc, .desc,
                      hint: L("这个镜头里有什么、发生了什么", "What is in this shot, what happens"))
                block(L("声音或台词", "Sound / dialogue"), nil, \.sound, .sound, hint: "")
                block(L("备注", "Notes"), nil, \.note, .note, hint: "")
                marks
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(info.id)
        }
        .onChange(of: app.focusDescription) {
            focus = .desc
            Focus.caretToEnd()
        }
        .onChange(of: app.focusMarkID) { _, id in
            guard let id else { return }
            app.focusMarkID = nil
            Task {
                try? await Task.sleep(for: .milliseconds(60))
                focus = .mark(id)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(app.layout.fullName(of: info))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(info.lengthText)　\(Timecode.frames(info.start, fps: app.player.fps)) – \(Timecode.frames(info.end, fps: app.player.fps))")
                .font(Theme.mono(10))
                .foregroundStyle(Theme.faint)
        }
    }

    private func choice(_ title: String, _ key: String, _ options: [String],
                        _ path: WritableKeyPath<Segment, String>) -> some View {
        ChoiceRow(title: title, key: key, options: options, value: info.seg[keyPath: path],
                  shown: Terms.shown, explain: Terms.full) { value in
            app.setField(info.id, path, value)
        }
    }

    private func block(_ title: String, _ key: String?, _ path: WritableKeyPath<Segment, String>,
                       _ field: Field, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 11)).foregroundStyle(Theme.dim)
                if let key { KeyCap(key).opacity(0.7) }
            }
            TextField(hint, text: Binding(get: { info.seg[keyPath: path] },
                                          set: { app.setField(info.id, path, $0) }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text)
                .lineLimit(field == .desc ? 3...14 : 1...10)
                .focused($focus, equals: field)
                .onSubmit { Focus.clear() }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 7))
        }
    }

    private var marks: some View {
        let list = app.marks(in: info)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(L("镜头内标记", "Markers")).font(.system(size: 11)).foregroundStyle(Theme.dim)
                KeyCap("M").opacity(0.7)
            }
            if list.isEmpty {
                Text(L("长镜头里想记下某一刻：停在那一帧，按 M。", "To note a moment in a long take: stop on that frame and press M."))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.faint)
            }
            ForEach(list) { mark in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Timecode.inner(mark.t - info.start))
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.accent)
                        .onTapGesture {
                            app.player.pause()
                            app.player.seek(to: mark.t)
                        }
                    TextField(L("这一刻发生了什么", "What happens at this moment"), text: Binding(get: { mark.text },
                                                           set: { app.setMarkText(mark.id, $0) }), axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text)
                        .focused($focus, equals: .mark(mark.id))
                        .onSubmit { Focus.clear() }
                    Text("×")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.faint)
                        .contentShape(Rectangle())
                        .onTapGesture { app.deleteMark(mark.id) }
                        .help(L("删掉这个标记", "Delete this marker"))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }
}

/// 一行可选的说法。点一下选中，再点一下取消；按标题旁边的键可以轮着换。
struct ChoiceRow: View {
    let title: String
    let key: String
    let options: [String]
    let value: String
    var custom = true
    var shown: (String) -> String = { $0 }      // 存的词在界面上怎么写（英文版里常用的词换成英文）
    var explain: (String) -> String? = { _ in nil }   // 鼠标停上去时的全称
    let set: (String) -> Void

    @State private var other = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 11)).foregroundStyle(Theme.dim)
                KeyCap(key).opacity(0.7)
            }
            Flow(spacing: 5) {
                ForEach(options, id: \.self) { option in
                    chip(shown(option), tip: explain(option), on: value == option) {
                        set(custom && value == option ? "" : option)
                    }
                }
                if custom {
                    if !value.isEmpty, !options.contains(value) {
                        chip(value, tip: nil, on: true) { set("") }
                    }
                    TextField(L("其他", "Other"), text: $other)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text)
                        .frame(width: 48)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .onSubmit {
                            let text = other.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !text.isEmpty { set(text) }
                            other = ""
                            Focus.clear()
                        }
                }
            }
        }
    }

    private func chip(_ text: String, tip: String?, on: Bool, action: @escaping () -> Void) -> some View {
        Text(text)
            .font(.system(size: 12, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? Color.black.opacity(0.85) : Theme.dim)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(on ? Theme.accent : Color.white.opacity(0.05), in: Capsule())
            .contentShape(Capsule())
            .onTapGesture(perform: action)
            .help(tip ?? "")
    }
}
