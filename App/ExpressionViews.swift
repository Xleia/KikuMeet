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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: expanded)
        }
        .frame(width: 17, height: 12.5)
        .rotationEffect(.degrees(sideBySide ? 0 : 90))
        .animation(nil, value: sideBySide)
        .foregroundStyle(accent)
    }
}

struct ExpressionPanel: View {
    @ObservedObject var writer: ExpressionModel
    let context: () -> GenerationContext
    let typing: Bool
    let sideBySide: Bool
    @Binding var expanded: Bool
    @Binding var reading: Bool
    let openSettings: () -> Void
    let openPhrases: () -> Void
    @State private var history = false
    @State private var composing = false
    @State private var confirmFavorite: ExpressionRecord?
    @AppStorage("expression.back") private var autoTranslate = false

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 44,height: 44).contentShape(Rectangle()) }
            .accessibilityLabel(label)
    }
    private var readingSizeButton: some View {
        Button { expanded.toggle() } label: {
            ReadingSizeIcon(sideBySide: sideBySide, expanded: expanded)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "恢复分区" : "放大照读")
    }
    private var title: some View {
        HStack(spacing: 0) {
            Label("我想说",systemImage: "square.and.pencil").font(.headline).lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            icon("clock.arrow.circlepath","生成历史及收藏") { history = true }
            readingSizeButton
            icon("viewfinder","全屏照读") { reading = true }.disabled(writer.current == nil || writer.working)
        }
    }
    private var options: some View {
        HStack(spacing: 5) {
            Menu {
                Picker("表达方式",selection: $writer.style) {
                    ForEach(SpeechStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: { Text(writer.style.rawValue); Image(systemName:"chevron.down").imageScale(.small) }
            Menu {
                Picker("速度",selection: $writer.speed) {
                    ForEach(ExpressionSpeed.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: { Text(writer.speed.rawValue); Image(systemName:"chevron.down").imageScale(.small) }
            Spacer(minLength: 0)
            if let version = writer.current?.version {
                let source = version.local ? "本地翻译" : "AI 生成"
                Text(writer.showOld ? "上一条" : source + String(format:" · %.1f 秒",version.seconds))
                    .foregroundStyle(.secondary).font(.caption)
            } else {
                Button(writer.config.enabled ? "AI 服务" : "本地模式", action: openSettings)
            }
        }.font(.subheadline).lineLimit(1).minimumScaleFactor(0.75).frame(minHeight: 42)
    }
    private var editor: some View {
        HStack(spacing: 3) {
            ZStack(alignment: .leading) {
                if writer.draft.isEmpty { Text("输入中文或关键词").font(.subheadline).padding(.leading,5).foregroundStyle(.secondary).allowsHitTesting(false) }
                DraftEditor(text: $writer.draft, submitted: writer.current?.input, composing: $composing)
            }.frame(height: typing ? 50 : 44)
            if typing { icon("keyboard.chevron.compact.down","收起键盘") { hideKeyboard() } }
            if !writer.draft.isEmpty && !composing {
                icon("xmark.circle.fill","清空输入") { writer.draft = "" }.foregroundStyle(.secondary)
            }
            Button {
                if writer.working { writer.cancel() }
                else {
                    hideKeyboard()
                    writer.submit(context: context())
                }
            } label: {
                HStack(spacing: 4) {
                    if writer.working { ProgressView().tint(.white).controlSize(.small) }
                    else { Image(systemName: "sparkles") }
                    Text(writer.working ? "取消" : writer.input.count > 300 ? "超长" : "生成")
                }.font(.subheadline.bold()).fixedSize().padding(.horizontal,10).frame(minHeight:44)
                    .foregroundStyle(.white).background(brand, in: RoundedRectangle(cornerRadius:12))
            }.buttonStyle(.plain).disabled(!writer.working && (!writer.canSubmit || composing))
                .opacity(writer.working || (writer.canSubmit && !composing) ? 1 : 0.5)
        }.padding(5).background(canvas,in: RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).stroke(typing ? accent : Color.secondary.opacity(0.6)))
    }
    private var result: some View {
        ScrollView {
            VStack(alignment: .leading,spacing: 6) {
                if writer.input.count > 300 { Text("每次最多 300 字，请分段输入。").foregroundStyle(.orange) }
                if let note = writer.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                if let row = writer.current {
                    JapaneseReading(text: row.version.text, scale: expanded ? 1.18 : 1)
                    if let chinese = row.version.translation {
                        Text("回译 · " + chinese).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if let error = writer.backError { Text(error).font(.caption).foregroundStyle(.orange) }
                    if row.version.local && writer.config.enabled && !writer.showOld {
                        Button("AI 重新生成") { writer.submit(context: context()) }
                    }
                } else if !writer.working {
                    Text(writer.config.enabled ? "点「生成」发送输入和获准的辅助信息。可在 Aa 查看本场授权。" : "当前使用本地中译日。可在 AI 服务中配置模型。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,6)
        }.id(writer.current?.version.id)
    }
    private var actions: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing: 4) {
                Menu {
                    ForEach(ExpressionEdit.allCases, id: \.self) { action in
                        Button(action.rawValue) { writer.submit(action, context: context()) }
                    }
                } label: { Label("改写",systemImage:"arrow.triangle.2.circlepath").padding(.horizontal,8).frame(height:44) }
                .disabled(composing || writer.current == nil || writer.showOld || !writer.config.enabled)
                Button(writer.translating ? "回译中" : "回译") { writer.backTranslate() }
                    .disabled(writer.current == nil || writer.translating || writer.current?.version.translation != nil)
                    .frame(minWidth:44,minHeight:44)
                icon("arrow.uturn.backward","上一版") { writer.undo() }.disabled((writer.current?.index ?? 0) == 0 || writer.working)
                icon(writer.current.map(writer.isSaved) == true ? "star.fill" : "star","收藏或取消收藏") {
                    confirmFavorite = writer.current
                }.disabled(writer.current == nil)
                icon("doc.on.doc","复制日语") { UIPasteboard.general.string = writer.current?.version.text }
                    .disabled(writer.current == nil)
                Menu {
                    Button("智能回答与术语", action: openPhrases)
                    Button("AI 服务",action:openSettings)
                    Button("复制输入") { UIPasteboard.general.string = writer.draft }.disabled(writer.input.isEmpty)
                    Button("粘贴输入") { if let value = UIPasteboard.general.string { writer.draft = value } }
                } label: { Image(systemName:"ellipsis").frame(width:44,height:44) }.accessibilityLabel("更多")
            }.font(.subheadline.weight(.medium))
        }.fixedSize(horizontal:false,vertical:true)
    }
    var body: some View {
        VStack(spacing: 0) {
            if !typing { title; options }
            editor
            if !typing { result; Divider(); actions }
            else if writer.input.count > 300 { Text("请将输入分为每段 300 字以内").font(.caption) }
        }
        .padding(.horizontal,10).background(surface)
        .onDisappear { composing = false }
        .sheet(isPresented:$history) { ExpressionHistory(writer:writer) }
        .alert(item:$confirmFavorite) { item in
            let saved = writer.isSaved(item)
            return Alert(title: Text(saved ? "删除本机收藏？" : "收藏通用表达？"),
                         message: Text(saved ? "本场记录仍会保留。" : "仅将本条中文和日语保存在本机。请勿收藏客户或会议机密。"),
                         primaryButton: .default(Text(saved ? "删除" : "收藏")) { writer.favorite(item) },
                         secondaryButton: .cancel(Text("取消")))
        }
        .onChange(of: autoTranslate) { _,on in if on { writer.autoBack() } }
    }
}

private struct ExpressionHistory: View {
    @ObservedObject var writer: ExpressionModel
    @Environment(\.dismiss) private var dismiss
    @State private var saved = false
    var body: some View {
        NavigationStack {
            List {
                Picker("范围",selection:$saved) { Text("本场记录").tag(false); Text("我的收藏").tag(true) }.pickerStyle(.segmented)
                ForEach(saved ? writer.favorites : writer.log.history) { row in
                    Button {
                        writer.restore(row)
                        dismiss()
                    } label: {
                        VStack(alignment:.leading,spacing:7) {
                            Text(row.date,style:.time).font(.caption)
                            Text(row.version.text).font(.headline).foregroundStyle(.primary)
                            Text(row.input).foregroundStyle(.secondary)
                        }
                    }.swipeActions {
                        if saved { Button("删除收藏", role:.destructive) { writer.favorite(row) } }
                    }
                }
                Text("点按记录恢复内容。仅主动收藏的通用表达跨会议保留。").font(.footnote).foregroundStyle(.secondary)
            }.navigationTitle("生成历史").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("关闭") { dismiss() } } }
        }
    }
}

struct ExpressionReader: View {
    @ObservedObject var meeting: MeetingModel
    let version: ExpressionVersion
    var parallel: [String] = []
    var reportLines: [String]? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var playing = false
    @State private var speed = 1.0
    @State private var showChinese = false
    @State private var options = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var lines: [String] { reportLines ?? ReadingLines.split(version.text) }
    private func advance(_ delta: Int) {
        index = max(0,min(lines.count-1,index+delta))
    }
    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button("返回") { dismiss() }.frame(minWidth:44,minHeight:44)
                Spacer()
                Text("\(index+1) / \(lines.count)").monospacedDigit()
                Spacer()
                Button("Aa") { options = true }.frame(width:44,height:44)
                if meeting.phase != .idle {
                    MeetingControls(model: meeting)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:20) {
                        ForEach(lines.indices,id:\.self) { n in
                            VStack(alignment: .leading, spacing: 6) {
                                JapaneseReading(text: lines[n],scale: n == index ? 1.52 : 1)
                                if n == index && parallel.indices.contains(n) {
                                    Text(parallel[n]).font(.body).foregroundStyle(.secondary)
                                }
                            }
                                .padding(.leading,14).opacity(n == index ? 1 : 0.69)
                                .overlay(alignment:.leading) {
                                    if index == n { Capsule().fill(accent).frame(width:5) }
                                }
                                .contentShape(Rectangle()).onTapGesture {
                                    playing = false
                                    if index == n { advance(1) } else { index = n }
                                }.id(n)
                        }
                        if showChinese, let back = version.translation { Text(back).foregroundStyle(.secondary) }
                    }.padding(.vertical,10)
                }
                .onScrollPhaseChange { _,phase in if phase == .interacting { playing = false } }
                .onChange(of:index) { _,n in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration:0.23)) {
                        proxy.scrollTo(n,anchor:.center)
                    }
                }
            }
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:16) {
                    Button("上一句") { playing = false; advance(-1) }.disabled(index == 0)
                    Button(playing ? "暂停滚动" : "自动滚动") {
                        if !playing && index+1 == lines.count { index = 0 }
                        playing.toggle()
                    }.buttonStyle(.borderedProminent)
                    Button("下一句") { playing = false; advance(1) }.disabled(index+1 >= lines.count)
                    Menu(String(format:"%.1f×",speed)) {
                        ForEach([0.5,0.8,1.0,1.2,1.5,2.0],id:\.self) { factor in
                            Button(String(format:"%.1f×",factor)) { speed = factor }
                        }
                    }
                    if version.translation != nil { Toggle("回译",isOn:$showChinese).fixedSize() }
                }.frame(minHeight:44)
            }.fixedSize(horizontal:false,vertical:true).defaultScrollAnchor(.center,for:.alignment)
        }.padding(.horizontal,16)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = meeting.phase == .running }
        .onChange(of:options) { _,open in if open { playing = false } }
        .sheet(isPresented:$options) { NavigationStack { Form { ReadingSettings() }.toolbar {
            ToolbarItem(placement:.confirmationAction) { Button("完成") { options = false } }
        } } }
        .task(id: "\(playing)-\(index)-\(speed)") {
            guard playing, lines.indices.contains(index) else { return }
            do { try await Task.sleep(for:.seconds(max(1.6,Double(lines[index].count)/5.0)/speed)) }
            catch { return }
            if index+1 < lines.count { advance(1) } else { playing = false }
        }
    }
}
