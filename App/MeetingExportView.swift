import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

/// A frozen preview shared by both system destinations. No app-managed temporary files.
struct ExportDocument: Transferable {
    let name: String
    let content: String
    let format: MeetingExport.Format
    static let markdown = UTType(filenameExtension: "md") ?? UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
    var type: UTType { format == .text ? .plainText : Self.markdown }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { (file: Self) in Data(file.content.utf8) }
            .exportingCondition { $0.format == .text }
            .suggestedFileName { $0.name }
        DataRepresentation(exportedContentType: markdown) { (file: Self) in Data(file.content.utf8) }
            .exportingCondition { $0.format == .markdown }
            .suggestedFileName { $0.name }
    }
}

struct MeetingExportView: View {
    let source: MeetingExport
    private let available: Set<MeetingExport.Part>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var format = MeetingExport.Format.text
    @State private var parts: Set<MeetingExport.Part>
    @State private var includeTitle = false
    @State private var preview: ExportDocument?
    @State private var preparing = false
    @State private var presenting = false

    init(source: MeetingExport) {
        self.source = source
        available = source.available
        _parts = State(initialValue: source.defaults)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("文件格式", selection: $format) {
                        ForEach(MeetingExport.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if source.title != nil { Toggle("包含会议标题", isOn: $includeTitle) }
                    ForEach(MeetingExport.Part.allCases, id: \.self) { part in
                        Toggle(part.rawValue, isOn: Binding(
                            get: { parts.contains(part) },
                            set: { if $0 { parts.insert(part) } else { parts.remove(part) } }
                        )).disabled(!available.contains(part))
                    }
                } header: {
                    Text("\(MeetingDate.text(source.startedAt)) · 整场 \(source.lines.count) 条定稿")
                } footer: {
                    Text("范围为整场会议，包括搜索隐藏的内容。")
                    if source.items.isEmpty {
                        Text("如需摘要或待办，请先打开「会议摘要与待办」，在整理结果页点「导出」。")
                    } else {
                        Text("摘要和待办可能引用原句，即使未选字幕也请仔细核对。")
                    }
                }
                Section {
                    Button {
                        preparing = true
                    } label: {
                        HStack {
                            Label("预览导出内容", systemImage: "doc.text.magnifyingglass")
                            Spacer()
                            if preparing { ProgressView() }
                        }.frame(minHeight: 44)
                    }.disabled(parts.isEmpty)
                } footer: {
                    Text("不自动保存会议，不调用 AI。导出文件为明文，删除会议不会删除已导出的副本。")
                }
            }
            .disabled(preparing || phase != .active)
            .navigationTitle("导出会议")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .navigationDestination(isPresented: $presenting) {
                if let preview { ExportPreview(file: preview) }
            }
        }
        .opacity(phase == .active ? 1 : 0)
        .onChange(of: presenting) { _, shown in if !shown { preview = nil } }
        .task(id: preparing) {
            guard preparing else { return }
            defer { preparing = false }
            let snapshot = source
            let selection = parts
            let style = format
            let title = includeTitle
            let text = await Task.detached(priority: .userInitiated) {
                snapshot.render(style, parts: selection, includeTitle: title)
            }.value
            guard let text, !Task.isCancelled, phase == .active else { return }
            preview = ExportDocument(name: source.fileName(style), content: text, format: style)
            presenting = true
        }
    }
}

private struct ExportPreview: View {
    let file: ExportDocument
    @State private var saving = false
    @State private var status: String?

    var body: some View {
        ScrollView {
            Text(verbatim: file.content).font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle("导出预览")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Text("请确认有权导出，并核对接收人或云盘位置。")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 24) {
                    Button { status = nil; saving = true } label: {
                        Label("存储到文件", systemImage: "folder").frame(minHeight: 44)
                    }
                    ShareLink(item: file, preview: SharePreview(file.name, image: Image(systemName: "doc.text"))) {
                        Label("分享", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                    }
                }.disabled(saving)
            }.padding(.horizontal).padding(.top, 6).frame(maxWidth: .infinity).background(.bar)
        }
        .fileExporter(isPresented: $saving, item: file, contentTypes: [file.type], defaultFilename: file.name) { result in
            switch result {
            case .success: status = "已存储到所选位置"
            case .failure: status = "未能存储，请检查可用空间和目录权限后重试。"
            }
        } onCancellation: { saving = false }
        .alert(status ?? "", isPresented: Binding(get: { status != nil }, set: { if !$0 { status = nil } })) {
            Button("好") { status = nil }
        }
    }
}
