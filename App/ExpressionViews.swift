import SwiftUI
import UIKit

private struct DraftEditor: UIViewRepresentable {
    @Binding var text: String
    let submitted: String?
    @Binding var composing: Bool
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UITextViewDelegate {
        var owner: DraftEditor
        init(_ owner: DraftEditor) { self.owner = owner }
        func textViewDidChange(_ view: UITextView) {
            owner.composing = view.markedTextRange != nil
            if view.markedTextRange == nil { owner.text = view.text }
        }
        func textViewDidEndEditing(_ view: UITextView) {
            guard owner.composing else { return }
            owner.composing = false
            if view.markedTextRange == nil && owner.text != view.text { owner.text = view.text }
        }
        func textViewDidBeginEditing(_ view: UITextView) {
            if !view.text.isEmpty, view.text.trimmingCharacters(in: .whitespacesAndNewlines) == owner.submitted {
                DispatchQueue.main.async {
                    if view.isFirstResponder, view.markedTextRange == nil { view.selectAll(nil) }
                }
            }
        }
    }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.accessibilityLabel = "中文或关键词"
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.owner = self
        if view.markedTextRange == nil && view.text != text { view.text = text }
    }
}

struct ReadingSizeIcon: View {
    let sideBySide: Bool
    let expanded: Bool

    var body: some View {
        // Match the neighbouring toolbar symbols without shrinking the hit target.
        ZStack {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .strokeBorder(lineWidth: 1.15)
            Path { path in
                path.move(to: CGPoint(x: 5.8, y: 0.8))
                path.addLine(to: CGPoint(x: 5.8, y: 11.7))
                path.move(to: CGPoint(x: 14.3, y: 6.25))
                path.addLine(to: CGPoint(x: 8.4, y: 6.25))
                path.move(to: CGPoint(x: 11, y: 3.65))
                path.addLine(to: CGPoint(x: 8.4, y: 6.25))
                path.addLine(to: CGPoint(x: 11, y: 8.85))
            }
            .stroke(style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round))
            // Mirror only the strokes in the local split axis. The frame stays still.
            .scaleEffect(x: expanded ? -1 : 1, y: 1)
        }
        .frame(width: 17, height: 12.5)
        .rotationEffect(.degrees(sideBySide ? 0 : 90))
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
        .foregroundStyle(accent)
    }
}

struct SpeakingPane: View {
    @ObservedObject var live: LiveConversation
    @ObservedObject var writer: ExpressionModel
    let wide: Bool
    let typing: Bool
    let quoteTranslation: String?
    let roomy: Bool
    @AppStorage("v022.customGlossary") private var glossary = Data()
    @State private var composing = false
    @State private var scroll = ScrollPosition(edge: .top)

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func generate(rewrite: Bool = false) {
        guard !composing else { return }
        hideKeyboard()
        live.generate(config: writer.config, speed: writer.speed, custom: ITGlossary.decode(glossary), rewrite: rewrite)
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).foregroundStyle(accent)
    }

    private var title: some View {
        HStack(spacing: 2) {
            if live.browsing {
                Text("本场发言").font(.headline)
                Spacer()
                icon("xmark", "关闭发言历史") { live.browsing = false }
            } else {
                if !live.expanded && !live.page.options.isEmpty && !live.page.showingOptions {
                    icon("chevron.left", "返回候选回答") { hideKeyboard(); live.showOptions() }
                }
                Text(live.answering ? "正在回答" : "我想说").font(.headline)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if !live.expanded {
                    icon("clock.arrow.circlepath", "本场发言历史") { hideKeyboard(); live.browsing = true }
                }
                Button {
                    hideKeyboard()
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { live.expanded.toggle() }
                } label: {
                    ReadingSizeIcon(sideBySide: wide, expanded: live.expanded)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(live.expanded ? "恢复分区" : "放大照读")
                    .disabled(!live.expanded && (live.page.result == nil || live.page.showingOptions))
            }
        }.frame(minHeight: 44)
    }

    @ViewBuilder private var quote: some View {
        if let analysis = live.page.analysis {
            QuoteCard(live: live, analysis: analysis, translation: quoteTranslation,
                      compact: typing, wide: wide, dismissKeyboard: hideKeyboard)
        }
    }

    private var answerForm: Bool {
        live.answering && live.enabled && !live.browsing && !live.expanded && roomy &&
            !typing && live.page.result == nil && !live.page.showingOptions
    }

    private var submit: some View {
        Button {
            if live.working { live.cancel() } else { generate() }
        } label: {
            if answerForm {
                Label(live.working ? "取消生成" : "生成日语回答",
                      systemImage: live.working ? "stop.fill" : "sparkles")
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(brand, in: RoundedRectangle(cornerRadius: 11))
            } else {
                Image(systemName: live.working ? "stop.fill" : "arrow.up")
                    .font(.headline).foregroundStyle(.white).frame(width: 36,height: 36)
                    .background(brand, in: Circle()).frame(width: 44,height: 44)
            }
        }.accessibilityLabel(live.working ? "取消生成" : (answerForm ? "生成日语回答" : "生成"))
            .disabled(!live.working && (!live.canSend || composing))
            .opacity(live.working || live.canSend && !composing ? 1 : 0.45)
    }

    private var editor: some View {
        HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                if live.page.draft.isEmpty {
                    Text(live.answering ? (live.speechAllowed ? "补充想法（可选）" : "输入你的想法") : "输入中文")
                        .font(.subheadline).padding(.leading, 5).foregroundStyle(.secondary).allowsHitTesting(false)
                }
                DraftEditor(text: $live.draft,
                            submitted: live.page.result?.input, composing: $composing)
            }.frame(height: typing ? 50 : (answerForm && !wide ? 62 : 44))
            if typing {
                icon("keyboard.chevron.compact.down","收起键盘") { hideKeyboard() }
            } else if !live.page.draft.isEmpty {
                icon("xmark.circle","清空输入") { live.edit("") }
            }
            if !answerForm { submit }
        }.padding(3).background(surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent.opacity(typing ? 0.75 : 0.28)))
    }

    private var choices: some View {
        VStack(spacing: 6) {
            ForEach(live.page.options.indices, id: \.self) { index in
                let choice = live.page.options[index]
                Button { live.select(choice) } label: {
                    HStack {
                        Text("\(index+1)").font(.footnote.bold()).foregroundStyle(accent)
                            .frame(width: 24, height: 24).background(accent.opacity(0.09), in: Circle())
                        Text(verbatim: choice.zh).multilineTextAlignment(.leading)
                            .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(accent)
                    }.frame(minHeight: 44).padding(.horizontal, 8)
                        .background(surface, in: RoundedRectangle(cornerRadius: 12))
                }.disabled(!live.enabled)
            }
        }
    }

    @ViewBuilder private func reading(_ item: ExpressionRecord) -> some View {
        JapaneseReading(text: item.version.text, scale: live.expanded ? 1.5 : 1)
        if let chinese = item.version.translation {
            Text(verbatim: chinese).font(live.expanded ? .title3 : .subheadline)
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if live.backError && live.enabled {
            Button("回译失败，重试") { live.backTranslateIfNeeded() }.foregroundStyle(accent)
        }
        if item.version.local { Text("本地翻译").font(.caption).foregroundStyle(accent) }
        if !live.expanded && live.enabled {
            Button { generate(rewrite: true) } label: {
                Label("重新生成", systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline).frame(minHeight: 44).foregroundStyle(accent)
            }.disabled(live.working)
        }
    }

    private var history: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if live.history.isEmpty { Text("本场暂无发言").foregroundStyle(.secondary) }
                ForEach(live.history) { item in
                    Button { live.restore(item) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.version.text)
                            Text(verbatim: item.version.translation ?? item.input)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .multilineTextAlignment(.leading).contentShape(Rectangle())
                    }
                    Divider()
                }
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !live.expanded { quote }
                if live.working {
                    ProgressView("正在生成…").font(.subheadline)
                }
                if let note = live.note {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                if live.page.showingOptions {
                    choices
                } else if let item = live.page.result {
                    reading(item)
                } else if !live.working && live.note == nil && !(answerForm && live.speechAllowed) {
                    Text(live.answering ? (live.speechAllowed ? "直接生成三个回答，或输入自己的想法。" : "请输入自己的想法，或点顶部 AI 开启发言与回答。") : "输入中文，生成日语表达。")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.top, 8)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, wide && answerForm ? 0 : 4)
        }.scrollPosition($scroll)
    }

    var body: some View {
        VStack(spacing: wide && answerForm ? 2 : 3) {
            if !typing || !wide { title }
            if live.browsing { history }
            else {
                if typing {
                    quote
                    Spacer(minLength: 0)
                } else { content }
                if !live.expanded && live.enabled {
                    if answerForm {
                        Text("你的回答").font(.subheadline.bold())
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if live.input.count > 300 {
                        Text("最多 300 字，当前 \(live.input.count) 字").font(.caption).foregroundStyle(.red)
                    }
                    editor
                    if answerForm { submit.padding(.top, wide ? 2 : 6) }
                }
            }
        }
        .padding(.horizontal, wide ? 10 : 16).padding(.bottom, typing ? 4 : 8)
        .buttonStyle(.plain)
        .onChange(of: live.enabled) { _, enabled in if !enabled { hideKeyboard() } }
        .onChange(of: live.page.question) { _, _ in scroll.scrollTo(edge: .top) }
        .onChange(of: live.quoteExpanded) { _, _ in scroll.scrollTo(edge: .top) }
        .onChange(of: live.page.result?.id) { _, _ in scroll.scrollTo(edge: .top) }
        .onChange(of: live.page.showingOptions) { _, _ in scroll.scrollTo(edge: .top) }
    }
}
