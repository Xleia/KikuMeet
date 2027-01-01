import SwiftUI

struct GlossaryDraft: Identifiable {
    let id = UUID()
    let original: String?
    let entry: GlossaryEntry

    static func save(_ entry: GlossaryEntry, original: String?, data: Binding<Data>) -> String? {
        guard let normalized = ITGlossary.normalized(entry) else {
            return "请输入有效术语及中文释义（术语最多 80 字、释义 240 字）。"
        }
        var entries = ITGlossary.decode(data.wrappedValue).filter { $0.term != original }
        guard !entries.contains(where: { ITGlossary.key($0.term) == ITGlossary.key(normalized.term) }) else { return "已存在同名自定义词条，请编辑原词条。" }
        guard entries.count < ITGlossary.customLimit else { return "最多保存 100 条自定义术语。" }
        entries.append(normalized)
        guard let encoded = ITGlossary.encode(entries) else { return "保存失败，请重试。" }
        data.wrappedValue = encoded
        return nil
    }
}
struct GlossaryView: View {
    @Binding var data: Data
    let meeting: MeetingModel
    @State private var category = ""
    @State private var onlyCustom = false
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var draft: GlossaryDraft?
    private var custom: [GlossaryEntry] { ITGlossary.decode(data) }
    private func store(_ entries: [GlossaryEntry]) -> String? {
        guard let encoded = ITGlossary.encode(entries) else { return "保存失败，请重试。" }
        data = encoded; return nil
    }
    private func row(_ entry: GlossaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(entry.term).font(.headline).foregroundStyle(.primary)
                if let category = entry.category {
                    Spacer()
                    Text(category).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !entry.reading.isEmpty && entry.reading != entry.term {
                Text(entry.reading).font(.subheadline).foregroundStyle(accent)
            }
            Text(entry.meaning).foregroundStyle(.primary)
            if entry.allowGeneration == true {
                Label("允许匹配后发送", systemImage: "checkmark.shield").font(.caption).foregroundStyle(accent)
            }
        }.padding(.vertical, 3)
    }

    private func detail(_ entry: GlossaryEntry) -> some View {
        List {
            Section("日语与中文") {
                Text(entry.term).font(.title2.bold())
                Text(entry.reading).foregroundStyle(accent)
                Text(entry.meaning)
            }.textSelection(.enabled)
            if !entry.synonyms.isEmpty {
                Section("别名与常用说法") {
                    Text(entry.synonyms.joined(separator: "、")).textSelection(.enabled)
                }
            }
            if let example = entry.example {
                Section("会议例句") {
                    JapaneseReading(text: example).textSelection(.enabled)
                }
            }
            Section {
                Button("自定义此词条") { draft = .init(original: nil, entry: entry) }
            } footer: {
                Text("自定义词条优先，删除后恢复内置释义。例句仅供本地查阅。")
            }
        }
        .navigationTitle(entry.category ?? "术语详情").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { MeetingControls(model: meeting) } }
    }

    var body: some View {
        let local = custom
        let results = ITGlossary.search(query, category: onlyCustom || category.isEmpty ? nil : category, custom: local)
        return NavigationStack {
            List {
                Section {
                    Picker("范围", selection: $onlyCustom) {
                        Text("全部词条").tag(false)
                        Text("自定义 \(local.count)/\(ITGlossary.customLimit)").tag(true)
                    }.pickerStyle(.segmented)
                    if !onlyCustom {
                        Picker("内置分类", selection: $category) {
                            Text("全部 \(ITGlossary.entries.count) 条").tag("")
                            ForEach(ITGlossary.categories, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                if !results.custom.isEmpty {
                    Section("自定义术语（\(results.custom.count)）") {
                        ForEach(results.custom) { entry in
                            Button { draft = .init(original: entry.term, entry: entry) } label: {
                                row(entry)
                            }.buttonStyle(.plain)
                            .swipeActions {
                                Button("删除", role: .destructive) {
                                    _ = store(custom.filter { $0.term != entry.term })
                                }
                            }
                        }
                    }
                }
                if !onlyCustom && !results.builtIns.isEmpty {
                    Section("内置术语（\(results.builtIns.count)）") {
                        ForEach(results.builtIns) { entry in
                            NavigationLink { detail(entry) } label: { row(entry) }
                        }
                    }
                }
                if results.custom.isEmpty && (onlyCustom || results.builtIns.isEmpty) {
                    Text("没有匹配的词条。可切换范围，或点右上角 + 新增自定义术语。")
                        .foregroundStyle(.secondary)
                }
                Section {
                    Text("词库检索在本机完成。字幕提示与 AI 授权独立，生成时只发送已授权且匹配的日语、读音和中文释义。请勿保存客户机密。").font(.footnote)
                }
            }.navigationTitle("IT 术语词库")
                .searchable(text: $query, prompt: "中文、日语、假名或缩写")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { MeetingControls(model: meeting) }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            draft = .init(original: nil, entry: .init(term: "", reading: "", meaning: ""))
                        } label: { Image(systemName: "plus") }.accessibilityLabel("添加术语")
                    }
                }
                .sheet(item: $draft) { item in
                    GlossaryEditor(draft: item) { entry in GlossaryDraft.save(entry, original: item.original, data: $data) }
                }
        }
    }
}
struct GlossaryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var term: String
    @State private var reading: String
    @State private var meaning: String
    @State private var aliases: String
    @State private var showHint: Bool
    @State private var forGeneration: Bool
    @State private var error: String?
    let onSave: (GlossaryEntry) -> String?
    init(draft: GlossaryDraft, onSave: @escaping (GlossaryEntry) -> String?) {
        _term = State(initialValue: draft.entry.term)
        _reading = State(initialValue: draft.entry.reading)
        _meaning = State(initialValue: draft.entry.meaning)
        _aliases = State(initialValue: draft.entry.aliases ?? "")
        _showHint = State(initialValue: draft.entry.showInCaptions ?? true)
        _forGeneration = State(initialValue: draft.entry.allowGeneration ?? false)
        self.onSave = onSave
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("日语术语", text: $term)
                TextField("假名（可选）", text: $reading)
                TextField("中文释义", text: $meaning, axis: .vertical)
                TextField("中日同义词，用逗号分隔", text: $aliases, axis: .vertical)
                Toggle("字幕释义提示", isOn: $showHint)
                Toggle("允许 AI 生成时发送匹配词条", isOn: $forGeneration)
                Text("命中原词、读音、中文释义或同义词时发送日语、读音和中文释义。只添加允许使用的通用术语。").font(.footnote)
                if let error { Text(error).foregroundStyle(.orange).font(.caption) }
            }.navigationTitle("术语编辑").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            error = onSave(.init(term: term, reading: reading, meaning: meaning, aliases: aliases,
                                                 showInCaptions: showHint, allowGeneration: forGeneration))
                            if error == nil { dismiss() }
                        }.disabled(aliases.count > 240 || ITGlossary.normalized(.init(term: term, reading: reading, meaning: meaning)) == nil)
                    }
                }
        }
    }
}
