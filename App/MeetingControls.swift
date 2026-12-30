import SwiftUI

struct MeetingControls: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmEnd = false

    var body: some View {
        HStack(spacing: 4) {
            switch model.phase {
            case .running, .paused:
                let paused = model.phase == .paused
                Button {
                    if paused { model.resume() } else { model.pause() }
                } label: {
                    Text(paused ? "继续" : "暂停").font(.subheadline.bold())
                        .frame(minWidth: 50, minHeight: 44)
                        .foregroundStyle(.white).background(brand, in: Capsule())
                }
                .accessibilityLabel(paused ? "继续本次会议" : "暂停会议")
                .accessibilityHint(paused ? "重新核验并采集本场原音源" : "停止采集，保留会议内容")
                Button(role: .destructive) { confirmEnd = true } label: {
                    Image(systemName: "stop.fill").frame(width: 44, height: 44)
                        .foregroundStyle(.red).background(Color.red.opacity(0.12), in: Circle())
                }.accessibilityLabel("结束会议")
            case .preparing, .resuming:
                Button("取消") { model.cancelOpening() }.frame(minWidth: 44, minHeight: 44)
            case .pausing, .stopping:
                ProgressView().frame(width: 44, height: 44).accessibilityLabel(model.status)
            case .idle:
                EmptyView()
            }
        }
        .buttonStyle(.plain).fixedSize().layoutPriority(2)
        .disabled(scenePhase != .active)
        .alert("结束本次会议？", isPresented: $confirmEnd) {
            Button("取消", role: .cancel) {}
            Button("结束会议", role: .destructive) { model.stop() }
        } message: {
            Text("结束后无法续会，会前准备和汇报会清除。字幕和「我想说」记录可临时回看，不会自动保存。需要保留字幕时，请在结束后选择「保存本场」。")
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { confirmEnd = false } }
        .onChange(of: model.phase) { _, _ in confirmEnd = false }
    }
}
