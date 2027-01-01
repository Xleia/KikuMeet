import SwiftUI
import Translation

struct ExpressionSettings: View {
    @ObservedObject var writer: ExpressionModel
    @Environment(\.dismiss) private var dismiss
    @State private var config: ExpressionConfig
    @State private var secret = ""
    @State private var models = [String]()
    @State private var job: Task<Void,Never>?
    @State private var message: String?
    @State private var action: Action?
    @State private var checkingReverse = false
    @State private var installed: Bool?
    private enum Action: String, Identifiable {
        case save = "保存", test = "测试连接", list = "获取模型列表", remove = "删除密钥"
        var id: String { rawValue }
    }
    init(writer: ExpressionModel) {
        self.writer = writer
        var current = writer.config
        let name = current.model(writer.speed)
        if writer.speed == .fast { current.fast = name }
        if writer.speed == .quality { current.quality = name }
        _config = State(initialValue: current)
    }
    private var storedSite: Bool {
        guard let original = try? RelayAddress(writer.config.endpoint) else { return false }
        return (try? RelayAddress(config.endpoint)) == original
    }
    private func explanationFor(_ action: Action) -> String {
        if action == .remove { return "从本机钥匙串移除已保存的密钥，同时停用 AI 服务。" }
        let site = (try? RelayAddress(config.endpoint).base.absoluteString) ?? "尚未填写有效的 HTTPS 服务地址"
        switch action {
        case .save:
            return "服务地址 \(site)\n保存配置不会发送会议数据。每场单独授权发言或字幕增强，摘要另行确认。只发送必要文字，不发送音频。"
        case .test: return "向 \(site) 发送凭证和一条合成测试短句。使用当前模型，可能产生费用。"
        default: return "使用密钥向 \(site) 请求模型列表，不含会议数据。"
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("启用 AI 服务", isOn: $config.enabled)
                TextField("Base URL，例如 https://example.com/v1", text: $config.endpoint)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(storedSite ? "API Key（留空使用本机已存密钥）" : "API Key（更换服务须重新填写）", text: $secret)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("接口协议", selection: $config.api) {
                    ForEach(WireAPI.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                HStack {
                    Button("测试连接") { action = .test }
                    Spacer()
                    Button("获取模型列表") { action = .list }
                }.buttonStyle(.borderless).disabled(job != nil)
                if job != nil { ProgressView("连接中…") }
                if let message { Text(message).font(.footnote) }
            } header: { Text("OpenAI 兼容接口") } footer: {
                Text("填写服务商提供的 HTTPS 根地址，包含版本路径。密钥仅存本机钥匙串。日语生成和会议整理共用此设置，发送会议定稿前会单独确认。")
            }
            Section {
                switch writer.speed {
                case .balanced: modelField("模型", value: $config.balanced)
                case .fast: modelField("模型", value: $config.fast)
                case .quality: modelField("模型", value: $config.quality)
                }
            } header: { Text("会议使用的模型") } footer: {
                Text("字幕增强、发言和会议整理共用此模型。获取列表失败时可直接手填。")
            }
            Section("本地翻译") {
                LabeledContent("中文 → 日语", value: installed.map { $0 ? "已安装" : "未就绪" } ?? "检查中")
                Button("准备本地翻译资源") { checkingReverse = true }
            }
            Section {
                Button("删除本机 API Key", role: .destructive) { action = .remove }
            }
        }
        .navigationTitle("AI 服务").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    if config.enabled || !secret.isEmpty { action = .save }
                    else { execute(.save) }
                }.disabled(job != nil)
            }
        }
        .alert(item: $action) { selected in
            Alert(title: Text(selected.rawValue), message: Text(explanationFor(selected)),
                  primaryButton: .default(Text("确认")) { execute(selected) }, secondaryButton: .cancel(Text("取消")))
        }
        .onChange(of: config) { old, updated in
            job?.cancel(); job = nil; message = nil
            if old.endpoint != updated.endpoint { secret = ""; models = [] }
        }
        .onChange(of: secret) { _,_ in job?.cancel(); job = nil; message = nil }
        .onDisappear { job?.cancel(); job = nil }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            job?.cancel(); job = nil; secret = ""; action = nil
        }
        .task(id: checkingReverse) {
            if !checkingReverse {
                installed = await LanguageAvailability().status(from: AppleTranslation.target, to: AppleTranslation.source) == .installed
            }
        }
        .sheet(isPresented: $checkingReverse) { ReversePreparation() }
    }

    private func modelField(_ name: String, value: Binding<String>) -> some View {
        HStack {
            Text(name)
            TextField("模型名称", text: value).multilineTextAlignment(.trailing)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            if !models.isEmpty {
                Menu {
                    ForEach(models, id: \.self) { item in Button(item) { value.wrappedValue = item } }
                } label: { Image(systemName: "chevron.down.circle").frame(width: 44, height: 44) }
                .accessibilityLabel("选择\(name)模型")
            }
        }
    }

    private func execute(_ selected: Action) {
        message = nil
        do {
            if selected == .remove {
                try RelayKey.remove()
                var updated = writer.config
                updated.enabled = false
                writer.apply(updated)
                config = updated
                secret = ""
                dismiss()
                return
            }
            if selected == .save && !config.enabled && secret.isEmpty {
                var disabled = writer.config
                disabled.enabled = false
                disabled.timeout = config.timeout
                disabled.fallback = config.fallback
                writer.apply(disabled)
                dismiss()
                return
            }
            let address = try RelayAddress(config.endpoint)
            let supplied = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = supplied.isEmpty ? try RelayKey.read(for: address) : supplied
            guard key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ExpressionFailure.credential }
            if selected == .save {
                guard !config.enabled || !config.model(writer.speed).isEmpty else { throw ExpressionFailure.model }
                if !supplied.isEmpty { try RelayKey.save(key, for: address) }
                var value = config
                if value.balanced.isEmpty { value.balanced = config.model(writer.speed) }
                value.endpoint = address.base.absoluteString
                writer.apply(value)
                dismiss()
                return
            }
            let settings = config, speed = writer.speed
            job = Task {
                defer { if !Task.isCancelled { job = nil } }
                do {
                    if selected == .list {
                        let found = try await RelayClient.shared.models(config: settings, key: key)
                        try Task.checkCancellation()
                        models = found
                        message = "找到 \(found.count) 个模型，请在下方选择。"
                    } else {
                        let input = ExpressionRequest(input: "测试已完成", style: .natural, previous: nil, edit: nil)
                        let (_, api) = try await RelayClient.shared.generate(input, config: settings, speed: speed, key: key)
                        try Task.checkCancellation()
                        message = "测试成功 · \(api.rawValue) · \(speed.rawValue)"
                    }
                } catch {
                    if !Task.isCancelled { message = (error as? ExpressionFailure ?? .network).localizedDescription }
                }
            }
        } catch { message = (error as? ExpressionFailure ?? .keychain).localizedDescription }
    }
}

struct ReversePreparation: View {
    @Environment(\.dismiss) private var dismiss
    @State private var status = "等待系统确认…"

    nonisolated private func prepare(using session: TranslationSession) async {
        let message: String
        do {
            try await session.prepareTranslation()
            message = "资源准备完成，请返回检查。"
        } catch { message = "未完成准备，请检查网络及语言支持。" }
        guard !Task.isCancelled else { return }
        await MainActor.run { status = message }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text(status)
                Button("关闭") { dismiss() }
            }
            .navigationTitle("中文 → 日语")
            .translationTask(source: AppleTranslation.target, target: AppleTranslation.source, action: prepare(using:))
        }.presentationDetents([.medium, .large])
    }
}
