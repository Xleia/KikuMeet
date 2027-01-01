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

// The presenter lives outside the scrolling rows so a new final or rotation
// doesn't transfer an edit to the newest row or dismiss the keyboard.
struct CaptionEditor: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var edit: CaptionDraft
    @State private var choices = [CaptionSuggestion]()
    @State private var choicesFor: String?
    @State private var term: GlossaryDraft?
    @AppStorage("v022.customGlossary") private var glossary = Data()
    init(model: MeetingModel, edit: CaptionDraft) {
        self.model = model
        self.edit = edit
    }

    private var row: Segment { edit.row }
    private var draft: String { edit.text }
    private var stale: Bool { !edit.matches(model.transcript.row(id: row.id)) }
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var original: String { row.originalJapanese ?? row.japanese }
    private var selection: CaptionSuggestion? { choices.first { $0.preview == draft } }

    private var textPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("识别原文").font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: original)
                .font(.headline).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding()
                .background(surface, in: RoundedRectangle(cornerRadius: 15))
            if let conflict = row.recognitionConflict {
                Text("听写更新，请只修改本句").font(.footnote).foregroundStyle(.orange)
                Text(verbatim: conflict)
            }
            Text("修正后的日语").font(.subheadline).foregroundStyle(.secondary)
            TextField("输入日语", text: $edit.text, axis: .vertical)
                .lineLimit(2...8)
                .autocorrectionDisabled()
                .accessibilityLabel("编辑当前日语定稿")
                .padding(14).background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(accent.opacity(0.4)))
            Button { edit.text = original } label: {
                Label("恢复原文", systemImage: "arrow.counterclockwise").frame(minHeight: 44)
            }.disabled(draft == original)
        }
    }

    private var termsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !choices.isEmpty && !stale && (choicesFor == draft || selection != nil) {
                Text("候选词").font(.subheadline).foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(choices) { item in
                        Button { edit.text = item.preview } label: {
                            HStack {
                                Text(verbatim: item.replacement).font(.headline)
                                Spacer()
                                Text(verbatim: item.meaning).font(.subheadline).foregroundStyle(.secondary)
                                if selection == item { Image(systemName: "checkmark").foregroundStyle(accent) }
                            }.frame(minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint(item.preview)
                        Divider()
                    }
                    Button("保留原文") { edit.text = original }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.padding(.horizontal, 14).background(surface, in: RoundedRectangle(cornerRadius: 15))
            }
            Button {
                term = GlossaryDraft(original: nil, entry: .init(
                    term: selection?.replacement ?? (trimmed.count <= 16 ? trimmed : ""),
                    reading: "", meaning: selection?.meaning ?? ""))
            } label: {
                Label("加入个人术语", systemImage: "book")
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).padding(.horizontal, 14)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
            }.disabled(stale || trimmed.isEmpty)
            if stale {
                Text("字幕已更新，请取消后重新核对。").foregroundStyle(.orange).font(.footnote)
            } else {
                Text("确认后只重译这一句。个人术语需单独保存。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if model.phase == .running {
                Label("继续收音中", systemImage: "waveform").font(.footnote).foregroundStyle(accent)
            }
        }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let layout = proxy.size.width >= 560
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
                    : AnyLayout(VStackLayout(spacing: 14))
                ScrollView {
                    layout {
                        textPanel.frame(maxWidth: .infinity)
                        termsPanel.frame(maxWidth: .infinity)
                    }.padding(18)
                }.scrollDismissesKeyboard(.interactively)
            }
            .background(canvas.ignoresSafeArea())
            .navigationTitle("修正字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") {
                        if model.correct(row, to: trimmed) { dismiss() }
                    }.disabled(stale || !model.canCorrect || trimmed.isEmpty || trimmed == row.japanese)
                }
            }
        }
        .sheet(item: $term) { item in
            GlossaryEditor(draft: item) { entry in
                GlossaryDraft.save(entry, original: nil, data: $glossary)
            }
        }
        .interactiveDismissDisabled(draft != row.japanese)
        .task(id: draft) {
            let text = draft
            guard selection == nil else { return }
            if text != row.japanese {
                do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            }
            let alternatives = text == row.japanese ? row.alternatives : []
            let context = model.terminology ? model.transcript.nearbyJapanese(for: row) : ""
            let custom = ITGlossary.decode(glossary)
            let result = await Task.detached(priority: .userInitiated) {
                CaptionSuggestions.find(in: text, custom: custom, alternatives: alternatives, context: context)
            }.value
            if !Task.isCancelled && draft == text { choices = result; choicesFor = text }
        }
    }
}
