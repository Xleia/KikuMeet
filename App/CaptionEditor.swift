import SwiftUI

extension Segment {
    var correctionLabel: String {
        if recognitionConflict != nil { return "识别有更新 · 请核对" }
        return originalJapanese == nil ? "已定稿" : "已修正"
    }
}

// Owned by the meeting, never by a transient sheet or a scrolling row.
final class CaptionDraft: ObservableObject, Identifiable {
    let id = UUID()
    let row: Segment
    @Published var text: String

    init(_ row: Segment) {
        self.row = row
        text = row.japanese
    }

    func matches(_ current: Segment?) -> Bool {
        guard let current else { return false }
        return current.id == row.id && current.revision == row.revision &&
            current.recognitionConflict == row.recognitionConflict
    }
}

extension View {
    func captionLongPress(_ row: Segment, selection: Binding<CaptionDraft?>, enabled: Bool) -> some View {
        contentShape(Rectangle())
            .onLongPressGesture { if enabled { selection.wrappedValue = CaptionDraft(row) } }
            .accessibilityAction(named: Text("修正这条字幕")) { if enabled { selection.wrappedValue = CaptionDraft(row) } }
    }

    func withCaptionPencil(_ row: Segment, selection: Binding<CaptionDraft?>, enabled: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            self
            Button { selection.wrappedValue = CaptionDraft(row) } label: {
                Image(systemName: "pencil")
                    .font(.body.weight(.medium))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityLabel("修正这条字幕")
            .accessibilityValue(clockText(Double(row.span.start) / 1_000_000))
            .accessibilityIdentifier("caption.edit.\(row.id.uuidString)")
        }
    }
}

// The presenter lives outside the scrolling rows so a new final or rotation
// doesn't transfer an edit to the newest row or dismiss the keyboard.
struct CaptionEditor: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var edit: CaptionDraft
    @State private var choices = [CaptionSuggestion]()
    @State private var choicesFor: String?
    init(model: MeetingModel, edit: CaptionDraft) {
        self.model = model
        self.edit = edit
    }

    private var row: Segment { edit.row }
    private var draft: String { edit.text }
    private var stale: Bool { !edit.matches(model.transcript.row(id: row.id)) }
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("日语原文") {
                    Text(verbatim: row.originalJapanese ?? row.japanese)
                        .textSelection(.enabled)
                    if let conflict = row.recognitionConflict {
                        Text("听写更新，可能包含相邻句，请核对后只修改本句。").foregroundStyle(.orange)
                        Text(verbatim: conflict)
                    }
                    if let original = row.originalJapanese {
                        Button("恢复原文到草稿") { edit.text = original }
                    }
                }
                if choicesFor == draft && !choices.isEmpty && !stale {
                    Section("可能的用词 · 点选预览") {
                        ForEach(choices) { item in
                            Button { edit.text = item.preview } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(item.heard) → \(item.replacement) · \(item.meaning)").font(.headline)
                                    Text(verbatim: item.preview).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section {
                    TextField("输入日语", text: $edit.text, axis: .vertical)
                        .lineLimit(2...8)
                        .autocorrectionDisabled()
                        .accessibilityLabel("编辑当前日语定稿")
                } header: {
                    Text("修改后整句")
                } footer: {
                    if stale {
                        Text("字幕已更新，请取消后点铅笔重新核对。").foregroundStyle(.orange)
                    } else {
                        Text("确认后只重译这一条。已保存的会议和文件不会改变。")
                    }
                }
                if model.phase == .running {
                    Section("继续收音中") {
                        Text(verbatim: model.transcript.provisional.isEmpty
                            ? (model.transcript.segments.last?.japanese ?? "等待发言…") : model.transcript.provisional)
                            .lineLimit(3)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("修正字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认并重译") {
                        if model.correct(row, to: trimmed) { dismiss() }
                    }.disabled(stale || !model.canCorrect || trimmed.isEmpty || trimmed == row.japanese)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(draft != row.japanese)
        .task(id: draft) {
            let text = draft
            if text != row.japanese {
                do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            }
            let alternatives = text == row.japanese ? row.alternatives : []
            let context = model.terminology ? model.transcript.nearbyJapanese(for: row) : ""
            let custom = ITGlossary.decode(UserDefaults.standard.data(forKey: "v022.customGlossary") ?? Data())
            let result = await Task.detached(priority: .userInitiated) {
                CaptionSuggestions.find(in: text, custom: custom, alternatives: alternatives, context: context)
            }.value
            if !Task.isCancelled && draft == text { choices = result; choicesFor = text }
        }
    }
}
