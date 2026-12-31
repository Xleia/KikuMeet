import SwiftUI

extension MeetingModel {
    var exportSource: MeetingExport? {
        guard canSaveMeeting, let start = meetingStartedAt else { return nil }
        return MeetingExport(lines: SavedMeeting.finalLines(transcript.segments), startedAt: start)
    }

    var canSaveMeeting: Bool {
        mode == .live && phase == .idle && meetingStartedAt != nil && !transcript.segments.isEmpty
            && pendingCount == 0 && inFlightCount == 0
    }
}

struct SaveMeetingView: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var title = ""
    @State private var saving = false
    @State private var saved = false
    @State private var message: String?

    private var defaultTitle: String {
        guard let date = model.meetingStartedAt else { return "未命名会议" }
        return "会议 " + MeetingDate.text(date)
    }

    var body: some View {
        NavigationStack {
            Form {
                if saved {
                    Label("本场已保存，可在「已保存的会议」回看。", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(accent)
                } else {
                    Section("会议标题") {
                        TextField(defaultTitle, text: $title)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .onChange(of: title) { _, text in
                                if text.count > 80 { title = String(text.prefix(80)) }
                            }
                        if let date = model.meetingStartedAt {
                            LabeledContent("开始时间", value: MeetingDate.text(date))
                        }
                        LabeledContent("日语定稿", value: "\(model.transcript.segments.count) 条")
                        LabeledContent("已有中文译文", value: "\(translationCount) 条")
                    }
                    Section("仅保存这一次") {
                        Text("仅在获得保存许可后操作。标题、开始时间、字幕时间、当前确认的日语和有效译文会加密保存在这台 iPhone，供离线回看和搜索。不会保存修改前的副本、录音、临时字幕、会前资料或 AI 对话。")
                        Text("不会自动保存后续会议。记录保留至手动删除或卸载应用，不随设备备份迁移。请先检查译文，保存后不会自动更新。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let message { Text(message).foregroundStyle(.secondary) }
                    Button { save() } label: {
                        Label(saving ? "正在保存…" : "确认保存到本机", systemImage: "lock.doc")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.disabled(saving || !model.canSaveMeeting || phase != .active)
                }
            }
            .disabled(saving)
            .navigationTitle("保存本场").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(saved ? "完成" : "取消") { dismiss() }.disabled(saving)
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .opacity(phase == .active ? 1 : 0)
    }

    private var translationCount: Int {
        model.transcript.segments.reduce(into: 0) { count, row in
            if case .translated = row.translation { count += 1 }
        }
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .active, !saving, !saved, model.canSaveMeeting, let start = model.meetingStartedAt,
              let record = SavedMeeting(id: model.meetingID, startedAt: start,
                                        title: name.isEmpty ? defaultTitle : name,
                                        segments: model.transcript.segments) else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await MeetingArchive.shared.save(record)
                saved = true
            } catch MeetingArchive.Failure.duplicate {
                message = "本场已经保存，不会覆盖。请在「已保存的会议」中查看。"
            } catch {
                message = "无法确认保存。请解锁设备，检查可用空间和原签名账户，再查看已保存列表。本场字幕仍在内存中。"
            }
        }
    }
}

struct MeetingArchiveView: View {
    let writer: ExpressionModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    @State private var filterDay = false
    @State private var day = Date()
    @State private var revision = 0
    @State private var records: [MeetingArchive.Entry] = []
    @State private var loading = true
    @State private var loadFailed = false
    @State private var deleting = false
    @State private var deleteFailed = false
    @State private var confirmation: Removal?

    private struct Removal: Identifiable {
        let id = UUID()
        let ids: [UUID]
        let title: String
    }
    private struct Filter: Equatable {
        let text: String
        let day: Date?
        let revision: Int
        let active: Bool
    }
    private var filter: Filter {
        Filter(text: query, day: filterDay ? day : nil, revision: revision, active: phase == .active)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("按会议日期筛选", isOn: $filterDay)
                    if filterDay {
                        DatePicker("开始日期", selection: $day, displayedComponents: .date)
                            .environment(\.locale, MeetingDate.locale)
                            .environment(\.calendar, Calendar(identifier: .gregorian))
                    }
                }
                results
                if !loading && !loadFailed && !records.isEmpty && query.isEmpty && !filterDay {
                    Section {
                    Button("删除全部已保存会议", role: .destructive) {
                            confirmation = Removal(ids: records.map(\.id), title: "删除全部 \(records.count) 场已保存会议？")
                        }
                    } footer: {
                        Text("删除或卸载后无法从本应用恢复。已导出的副本需另行删除。")
                    }
                }
            }
            .navigationTitle("已保存的会议").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "标题、日语、中文或术语")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .disabled(deleting)
            .alert(item: $confirmation) { item in
                Alert(title: Text(item.title), message: Text("删除后无法恢复，不影响当前会议的临时字幕。"),
                      primaryButton: .destructive(Text("确认删除")) { remove(item.ids) },
                      secondaryButton: .cancel(Text("取消")))
            }
            .task(id: filter) { await refresh(filter) }
        }
        .opacity(phase == .active ? 1 : 0)
        .interactiveDismissDisabled(deleting)
        .onChange(of: phase) { _, value in
            if value != .active { confirmation = nil }
        }
    }

    @ViewBuilder private var results: some View {
        if deleteFailed { Text("部分记录未能删除，请检查下方列表后重试。").foregroundStyle(.orange) }
        if loading {
            ProgressView("正在读取本机记录…")
        } else if loadFailed {
            Text("无法读取本机会议，请确认设备已解锁且使用原签名账户。")
            Button("重试") { revision += 1 }
        } else if records.isEmpty {
            if query.isEmpty && !filterDay {
                ContentUnavailableView("还没有已保存的会议", systemImage: "lock.doc",
                                       description: Text("会议结束后选择「保存本场」，确认后才会出现在这里。"))
            } else {
                ContentUnavailableView("没有匹配的会议", systemImage: "magnifyingglass",
                                       description: Text("试试其他日期、标题或字幕关键词。"))
            }
        } else {
            Section {
                ForEach(records) { record in
                    Group {
                        if let date = record.date {
                            NavigationLink {
                                SavedMeetingDetail(id: record.id, writer: writer, query: query)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verbatim: record.title).font(.headline).lineLimit(2)
                                    Text("\(MeetingDate.text(date)) · \(record.count) 条定稿")
                                        .foregroundStyle(.secondary).font(.subheadline)
                                }.padding(.vertical, 4)
                            }
                        } else {
                            Label("此记录无法读取，已保留原文件", systemImage: "exclamationmark.triangle")
                        }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            confirmation = Removal(ids: [record.id], title: "删除「\(record.title)」？")
                        } label: { Label("删除", systemImage: "trash") }
                        .tint(.red)
                    }
                }
            } header: {
                Text("共 \(records.count) 场")
            } footer: {
                Text("左滑可删除单场。仅搜索本机已保存的字幕和标题。")
            }
        }
    }

    private func refresh(_ request: Filter) async {
        loading = true
        loadFailed = false
        records = []
        guard request.active else { return }
        do {
            if !request.text.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
            let matches = try await MeetingArchive.shared.entries(query: request.text, day: request.day)
            guard !Task.isCancelled, request == filter else { return }
            records = matches
        } catch {
            guard !Task.isCancelled, request == filter else { return }
            loadFailed = true
        }
        loading = false
    }

    private func remove(_ ids: [UUID]) {
        guard !deleting, phase == .active else { return }
        deleting = true
        deleteFailed = false
        Task {
            do { try await MeetingArchive.shared.delete(ids) }
            catch { deleteFailed = true }
            deleting = false
            revision += 1
        }
    }
}

private struct SavedMeetingDetail: View {
    let id: UUID
    let writer: ExpressionModel
    @State var query: String
    @State private var meeting: SavedMeeting?
    @State private var failed = false
    @State private var showDigest = false
    @State private var showExport = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let meeting {
                List {
                    Section {
                        Text(verbatim: meeting.title).font(.title3.bold())
                        Text(MeetingDate.text(meeting.startedAt)).foregroundStyle(.secondary)
                        Button { showDigest = true } label: {
                            Label("会议摘要与待办", systemImage: "text.badge.checkmark")
                        }
                        Button { showExport = true } label: {
                            Label("导出会议", systemImage: "square.and.arrow.up")
                        }
                    }
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    let matches = meeting.lines.indices.filter { term.isEmpty || meeting.lines[$0].matches(term) }
                    Section("字幕 · \(matches.count) / \(meeting.lines.count)") {
                        if matches.isEmpty { Button("查看全部字幕") { query = "" } }
                        ForEach(matches, id: \.self) { index in
                            let line = meeting.lines[index]
                            VStack(alignment: .leading, spacing: 6) {
                                Text(clockText(Double(line.startUS) / 1_000_000))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(verbatim: line.japanese)
                                Text(verbatim: line.chinese ?? "未保存译文").foregroundStyle(accent)
                            }.padding(.vertical, 6)
                        }
                    }
                }
                .searchable(text: $query, prompt: "搜索本场双语字幕")
                .autocorrectionDisabled()
            } else if failed {
                ContentUnavailableView("本场记录暂时无法读取", systemImage: "lock.doc")
            } else { ProgressView() }
        }
        .navigationTitle("会议详情").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showDigest) {
            if let meeting { MeetingDigestView(source: meeting.exportSource, writer: writer) }
        }
        .sheet(isPresented: $showExport) {
            if let meeting { MeetingExportView(source: meeting.exportSource) }
        }
        .onChange(of: phase) { _, value in
            if value != .active { showDigest = false; showExport = false }
        }
        .task(id: phase) {
            meeting = nil
            guard phase == .active else { return }
            failed = false
            do {
                let value = try await MeetingArchive.shared.load(id)
                if !Task.isCancelled { meeting = value }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}
