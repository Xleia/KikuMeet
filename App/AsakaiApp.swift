import SwiftUI
import Combine
import AVFoundation
import Translation
import UIKit

@main struct AsakaiApp: App {
    @StateObject private var model = MeetingModel(initialInput: .external)
    var body: some Scene { WindowGroup { MeetingView(model: model) } }
}

let appName = "KikuMeet 会议助手"
let brand = Color(red: 0, green: 117.0/255, blue: 105.0/255)
let accent = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.40, green: 0.87, blue: 0.78, alpha: 1)
        : UIColor(red: 0, green: 117.0/255, blue: 105.0/255, alpha: 1)
})
let canvas = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.06, green: 0.10, blue: 0.13, alpha: 1)
        : UIColor(red: 0.945, green: 0.96, blue: 0.96, alpha: 1)
})
let surface = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.10, green: 0.15, blue: 0.18, alpha: 1)
        : .white
})
func clockText(_ seconds: TimeInterval) -> String {
    let n = Int(max(0, seconds.isFinite ? seconds : 0))
    return String(format: "%02d:%02d:%02d", n/3600, n/60%60, n%60)
}
struct Resources: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @State private var reverse = false
    @State private var reverseReady: Bool?
    @State private var preparing = false
    var body: some View {
        NavigationStack {
            Form {
                Section("语言资源") {
                    LabeledContent("日语识别", value: model.speechStatus.label)
                    LabeledContent("中文翻译", value: model.translationStatus.label)
                    if !model.speechStatus.isReady { Button("准备日语资源") { model.refreshResources(downloadSpeech: true) }.disabled(model.busy) }
                    if !model.translationStatus.isReady { Button("准备日中翻译") { preparing = true }.disabled(model.busy) }
                    LabeledContent("中译日", value: reverseReady.map { $0 ? "已安装" : "未就绪" } ?? "检查中")
                    Button("准备中译日（我想说）") { reverse = true }.disabled(model.busy)
                    Button("重新检查") { model.refreshResources() }.disabled(model.busy)
                }
                Section("回答与权限") {
                    LabeledContent("麦克风", value: model.permissionStatus.rawValue)
                    Text("首次下载需要网络。AI 未开启时可使用本机翻译。").font(.footnote)
                }
                if let error = model.translationResourceError { Text(error).foregroundStyle(.orange) }
            }.navigationTitle("语言资源").toolbar {
                ToolbarItem(placement: .cancellationAction) { MeetingControls(model: model) }
                ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } }
            }
            .task(id: reverse) {
                if !reverse {
                    reverseReady = await LanguageAvailability().status(from: AppleTranslation.target, to: AppleTranslation.source) == .installed
                }
            }
            .sheet(isPresented: $reverse) { ReversePreparation() }
            .sheet(isPresented: $preparing, onDismiss: { model.cancelTranslationPreparation() }) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("日语 → 简体中文").font(.title2.bold())
                        Text("仅准备系统语言资源，不提交会议文本。首次下载需网络。")
                        Text(model.translationStatus.label)
                        if model.preparingTranslation { ProgressView() }
                        if let error = model.translationResourceError { Text(error).foregroundStyle(.orange) }
                        Button("关闭") { preparing = false }.buttonStyle(.bordered); Spacer()
                    }.padding().navigationTitle("翻译资源")
                    .translationTask(source: AppleTranslation.source, target: AppleTranslation.target, action: model.prepareTranslation(using:))
                }.presentationDetents([.medium, .large])
            }
        }
    }
}
struct DiagnosticsView: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    private func ms(_ value: Double?) -> String { value.map { String(format: "%.0f ms", $0) } ?? "未测量" }
    @ViewBuilder private func latencyRows(_ title: String, window: LatencyWindow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text("平均 \(ms(window.mean)) · P50 \(ms(window.percentile(0.50))) · P95 \(ms(window.percentile(0.95)))")
                .font(.caption).foregroundStyle(.secondary)
            Text("最近 \(window.samples.count) / 累计 \(window.totalCount) 次").font(.caption2).foregroundStyle(.secondary)
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section("资源与权限") {
                    LabeledContent("版本与构建号", value: model.diagnosticVersion)
                    LabeledContent("识别", value: model.speechStatus.label)
                    LabeledContent("翻译", value: model.translationStatus.label)
                    LabeledContent("麦克风", value: model.permissionStatus.rawValue)
                    Button("重新检查") { model.refreshResources() }.disabled(model.busy)
                }
                Section("会议状态") {
                    LabeledContent("状态", value: model.status)
                    LabeledContent("暂停 / 成功续会", value: "\(model.timeline.pauseCount) / \(model.timeline.resumeCount)")
                    Text("会议计时只累计采集时间。中断时请检查原音源。").font(.caption)
                }
                Section("本次日语出字") {
                    let timing = model.transcript.timing
                    LabeledContent("首批日语", value: timing.firstTextCount == 0 ? "未测量" : "\(timing.firstTextCount) 字")
                    LabeledContent("首次出字估算", value: ms(timing.firstTextMS))
                    LabeledContent("临时字幕更新", value: "\(timing.previewCount) 次")
                    LabeledContent("最近两次临时更新间隔", value: ms(timing.lastPreviewGapMS))
                    Text("首次出字从首段音频起点估算。更新间隔只统计同段内的文字变化，包含说话停顿。").font(.caption)
                }
                Section("最近一次耗时（非持久化）") {
                    LabeledContent("日语定稿延迟估算", value: ms(model.transcript.timing.finalLagMS))
                    LabeledContent("翻译", value: ms(model.translationMS))
                    Text("定稿延迟从片段结束算起，包含音频缓冲与系统调度时间。").font(.caption)
                }
                AudioDiagnosticSections(model: model, selectable: false)
                Section("音频与识别流") {
                    let metrics = model.audio.metrics
                    let events = model.transcript.events
                    LabeledContent("最近实际输入", value: model.audio.input)
                    LabeledContent("已处理输入", value: String(format: "%.1f s", metrics.inputSeconds))
                    LabeledContent("已送入识别器", value: String(format: "%.1f s", metrics.submittedSeconds))
                    LabeledContent("输入缓冲块", value: "\(metrics.buffers)")
                    if let wired = metrics.wired {
                        WiredMeterReadings(metrics: metrics, wired: wired)
                        LabeledContent("软件衰减", value: "\(-wired.gain.reductionDB) dB")
                    } else {
                        LabeledContent("RMS / 采样峰值", value: String(format: "%.0f / %.0f dBFS", metrics.rmsDB, metrics.peakDB))
                    }
                    LabeledContent("接近满幅的采样次数", value: "\(metrics.nearClipSamples)")
                    LabeledContent("最近连续低电平", value: String(format: "%.1f s", metrics.quietSeconds))
                    LabeledContent("临时结果回调", value: "\(events.volatileCallbacks)")
                    LabeledContent("原始定稿回调", value: "\(model.rawFinalCount)")
                    LabeledContent("组句后 / 接纳", value: "\(events.finalCallbacks) / \(events.acceptedFinals)")
                    LabeledContent("历史行数", value: "\(model.transcript.segments.count)")
                    LabeledContent("结果最晚音频位置", value: String(format: "%.1f s", events.latestAudioEnd))
                    LabeledContent("末次结果到达时间", value: events.latestCallbackAt.map { String(format: "%.1f s", $0) } ?? "未收到")
                    LabeledContent("待翻译 / 执行中", value: "\(model.pendingCount) / \(model.inFlightCount)")
                    if model.pendingCount >= 8 { Text("正式译文正在排队；原日语已保留。").foregroundStyle(.orange).font(.caption) }
                    if metrics.quietSeconds >= 3 { Text("检测到持续低电平；检查接线、音量或是否存在真实静音。").foregroundStyle(.orange).font(.caption) }
                    if metrics.nearClipSamples > 0 { Text("曾采样到接近满幅的峰值；可能过载，适当降低输出音量。").foregroundStyle(.orange).font(.caption) }
                    Text("电平约每 100 ms 刷新。外接输入逐块统计近 10 秒峰值。识别回调只统计有效时间范围，定稿接纳包含修订；差值不等同于丢句，静音也会产生时间差。").font(.caption)
                }
                Section("定稿处理明细") {
                    let totals = model.transcript.events
                    LabeledContent("新增 / 原文修订", value: "\(totals.insertions) / \(totals.revisions)")
                    LabeledContent("同文重放", value: "\(totals.replays)")
                    LabeledContent("多行覆盖次数 / 被替换行数", value: "\(totals.replacements) / \(totals.removedRows)")
                    LabeledContent("空文本 / 重叠不明", value: "\(totals.emptyFinals) / \(totals.ambiguousFinals)")
                    Text("接纳包括新增、原文修订和多行覆盖。历史行数等于新增行数加覆盖次数，再减去被替换行数。重试翻译不增加定稿数。").font(.caption)
                }
                Section("近 256 次延迟统计") {
                    latencyRows("日语定稿", window: model.transcript.timing.finalLatency)
                    latencyRows("临时更新间隔", window: model.transcript.timing.previewIntervals)
                    latencyRows("中文翻译", window: model.translationLatency)
                    latencyRows("翻译排队", window: model.translationWait)
                    Text("P50 为中位附近，P95 为高延迟分位；仅统计已测量样本，非实际屏幕渲染耗时。").font(.caption)
                }
                Section("可恢复错误") {
                    Text(model.errorMessage ?? "音源／识别：无")
                    Text(model.translationResourceError ?? "翻译资源：无")
                    Text(model.translationError ?? "字幕翻译：无")
                }
                Section("隐私") { Text("不保存音频、上下文或诊断日志。字幕仅在结束后手动确认保存时写入本机。仅在明确开始后采集。锁屏或进入后台即暂停，系统资源可能需联网下载。") }
            }.navigationTitle("诊断").toolbar {
                ToolbarItem(placement: .cancellationAction) { MeetingControls(model: model) }
                ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}
