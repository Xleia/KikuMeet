import SwiftUI

struct CaptionText: View {
    let japanese: String
    let chinese: String?
    let latest: Bool
    let pending: Bool
    @AppStorage("v050.captionSize") private var size = 1
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 19

    var body: some View {
        let factor: CGFloat = [0.9, 1, 1.16, 1.35][min(3, max(0, size))]
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: japanese)
                .font(.system(size: bodySize * factor * (latest ? 1.1 : 1), weight: latest ? .semibold : .medium))
                .foregroundStyle(Color.primary.opacity(pending ? 0.68 : 1))
                .lineSpacing(3)
            if let chinese, !chinese.isEmpty {
                Text(verbatim: chinese)
                    .font(.system(size: bodySize * factor * 0.84))
                    .foregroundStyle(Color.primary.opacity(pending ? 0.61 : 0.76))
            }
        }.fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CaptionStream: View {
    @ObservedObject var model: MeetingModel
    @ObservedObject var live: LiveConversation
    var ended = false
    @State private var selected: UUID?
    @State private var following = true
    @State private var position = ScrollPosition(edge: .top)
    private var newest: UUID? { model.transcript.segments.last?.id }
    private var partial: String { model.transcript.provisional }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !partial.isEmpty {
                    CaptionText(japanese: partial + "…", chinese: model.previewTranslation.chinese,
                                latest: true, pending: true)
                        .accessibilityValue("临时字幕，可能修正")
                        .padding(14).background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                }
                ForEach(model.transcript.segments.reversed()) { row in
                    VStack(alignment: .leading, spacing: 0) {
                        interruptedCaptions(after: row.id)
                        CaptionLine(row: row, latest: row.id == newest && partial.isEmpty,
                                    selected: $selected, model: model, live: live, ended: ended)
                    }.id(row.id)
                }
                interruptedCaptions(after: nil)
            }.scrollTargetLayout()
                .padding(.horizontal, 12).padding(.vertical, 10)
                .padding(.bottom, following ? 0 : 54)
        }
        .scrollPosition($position, anchor: .top)
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { following = false; selected = nil }
        }
        .onChange(of: newest) { _, _ in followIfNeeded() }
        .onChange(of: partial) { _, _ in followIfNeeded() }
        .overlay {
            if newest == nil && partial.isEmpty && model.timeline.captionMarkers(after: nil, ended: ended).isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform").font(.title).foregroundStyle(accent)
                    Text(model.phase == .running ? "正在收音，等待发言" : "没有定稿字幕")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !following {
                Button {
                    following = true
                    selected = nil
                    position.scrollTo(edge: .top)
                } label: {
                    Label("回到最新", systemImage: "arrow.up").font(.footnote.bold())
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .foregroundStyle(.white).background(brand, in: Capsule())
                }.padding(8)
            }
        }
    }
    private func followIfNeeded() {
        if following { position.scrollTo(edge: .top) }
    }
    private func interruptedCaptions(after id: UUID?) -> some View {
        ForEach(model.timeline.captionMarkers(after: id, ended: ended).reversed()) { marker in
            VStack(alignment: .leading) {
                if ended, let reason = marker.reason {
                    Label(reason, systemImage: "exclamationmark.circle")
                }
                if !marker.unfinished.isEmpty { Text("未定稿 · \(marker.unfinished)") }
            }.font(.footnote).foregroundStyle(.secondary).padding(10)
        }
    }
}

private struct CaptionLine: View {
    let row: Segment
    let latest: Bool
    @Binding var selected: UUID?
    @ObservedObject var model: MeetingModel
    @ObservedObject var live: LiveConversation
    let ended: Bool
    @State private var suspect: String?
    @State private var deferredEdit: CaptionDraft?
    @AppStorage("v022.customGlossary") private var glossary = Data()

    private var chinese: String? {
        if case .translated(let value) = row.translation { return value }
        return nil
    }
    private func edit() {
        guard model.canCorrect else { return }
        let draft = CaptionDraft(row)
        if selected == row.id && !latest {
            deferredEdit = draft
            selected = nil
        } else {
            model.correction = draft
        }
    }
    private var actions: some View {
        HStack(spacing: 8) {
            if row.recognitionConflict != nil || row.originalJapanese != nil {
                Button(row.correctionLabel, action: edit).font(.caption)
            }
            Spacer(minLength: 0)
            Button(action: edit) {
                Image(systemName: "pencil").frame(width: 44, height: 44)
            }
            .disabled(!model.canCorrect)
            .accessibilityLabel("修正这条字幕")
            .accessibilityIdentifier("caption.edit.\(row.id.uuidString)")
            if !ended {
                Divider().frame(height: 18)
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    live.expanded = false
                    live.quote(row, in: model.transcript)
                    selected = nil
                } label: {
                    Label("回答", systemImage: "arrowshape.turn.up.left")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }.disabled(!live.enabled)
                .accessibilityIdentifier("caption.answer.\(row.id.uuidString)")
            }
        }.foregroundStyle(accent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CaptionText(japanese: row.japanese, chinese: chinese, latest: latest, pending: false)
                .contentShape(Rectangle())
                .onTapGesture { selected = selected == row.id || latest ? nil : row.id }
                .accessibilityAction(named: Text("显示字幕操作")) { selected = row.id }
            if case .failed = row.translation {
                Button("翻译未完成 · 点此重试") { model.retry(row) }
                    .font(.footnote).frame(minHeight: 44).foregroundStyle(accent)
            }
            if let suspect {
                Button { edit() } label: {
                    Label("核对「\(suspect)」", systemImage: "questionmark.circle")
                        .font(.footnote).foregroundStyle(accent)
                }.frame(minHeight: 44)
            }
            if latest { actions }
        }
        .padding(.horizontal, 13).padding(.top, 12).padding(.bottom, latest ? 2 : 12)
        .background(latest ? accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .leading) {
            if latest { Capsule().fill(accent).frame(width: 3).padding(.vertical, 12) }
        }
        .overlay(alignment: .bottom) {
            if !latest { Divider() }
        }
        .popover(isPresented: Binding(get: { !latest && selected == row.id },
            set: { if !$0 && selected == row.id { selected = nil } })) {
            actions.fixedSize().padding(.horizontal, 10).buttonStyle(.plain)
                .presentationCompactAdaptation(.popover)
                .onDisappear {
                    if let draft = deferredEdit, model.canCorrect, model.correction == nil {
                        model.correction = draft
                    }
                    deferredEdit = nil
                }
        }
        .buttonStyle(.plain)
        .task(id: CheckKey(revision: row.revision, glossary: glossary)) {
            suspect = nil
            guard !row.userConfirmed, row.originalJapanese == nil else { return }
            let text = row.japanese, alternatives = row.alternatives
            let nearby = model.transcript.nearbyJapanese(for: row), data = glossary
            let word = await Task.detached(priority: .utility) {
                CaptionSuggestions.find(in: text, custom: ITGlossary.decode(data),
                    alternatives: alternatives, context: nearby).first?.heard
            }.value
            if !Task.isCancelled { suspect = word }
        }
    }
    private struct CheckKey: Equatable {
        let revision: Int
        let glossary: Data
    }
}
