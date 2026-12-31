import SwiftUI

extension Segment {
    var correctionLabel: String {
        if recognitionConflict != nil { return "识别有更新 · 长按核对" }
        return originalJapanese == nil ? "已定稿" : "已修正"
    }
}

extension View {
    func editableCaption(_ row: Segment, selection: Binding<Segment?>, enabled: Bool) -> some View {
        contentShape(Rectangle())
            .onLongPressGesture { if enabled { selection.wrappedValue = row } }
            .accessibilityAction(named: Text("修正这条字幕")) { if enabled { selection.wrappedValue = row } }
    }
}

// The presenter lives outside the scrolling rows so a new final or rotation
// doesn't transfer an edit to the newest row or dismiss the keyboard.
struct CaptionEditor: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var choices = [CaptionSuggestion]()
    let row: Segment

    init(model: MeetingModel, row: Segment) {
        self.model = model
        self.row = row
        _draft = State(initialValue: row.japanese)
    }

    private var stale: Bool {
        guard let current = model.transcript.row(id: row.id) else { return true }
        return row.revision != current.revision || row.recognitionConflict != current.recognitionConflict
    }
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("日语原文") {
                    Text(verbatim: row.originalJapanese ?? row.japanese)
                    if let conflict = row.recognitionConflict {
                        Text("听写更新，可能包含相邻句，请核对后只修改本句。").foregroundStyle(.orange)
                        Text(verbatim: conflict)
                    }
                    if let original = row.originalJapanese {
                        Button("恢复原文到草稿") { draft = original }
                    }
                }
                if !choices.isEmpty {
                    Section("可能的用词 · 点选预览") {
                        ForEach(choices) { item in
                            Button { draft = item.preview } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(item.heard) → \(item.replacement) · \(item.meaning)").font(.headline)
                                    Text(verbatim: item.preview).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section {
                    TextField("输入日语", text: $draft, axis: .vertical)
                        .lineLimit(2...8)
                        .autocorrectionDisabled()
                        .accessibilityLabel("编辑当前日语定稿")
                } header: {
                    Text("修改后整句")
                } footer: {
                    if stale {
                        Text("字幕已更新，请取消后长按最新定稿核对。").foregroundStyle(.orange)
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
        .task(id: row.id) {
            let text = row.japanese
            let custom = ITGlossary.decode(UserDefaults.standard.data(forKey: "v022.customGlossary") ?? Data())
            let result = await Task.detached(priority: .userInitiated) {
                CaptionSuggestions.find(in: text, custom: custom)
            }.value
            if !Task.isCancelled { choices = result }
        }
    }
}
