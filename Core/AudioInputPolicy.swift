import Foundation

enum AudioPort: Sendable, Equatable {
    case builtIn, usb, headset, line, unsupported
    var kind: InputKind? {
        switch self {
        case .builtIn: return .microphone
        case .usb, .headset, .line: return .external
        case .unsupported: return nil
        }
    }
}

struct AudioPortInfo: Equatable, Sendable {
    let name: String
    let rawType: String
    let type: AudioPort
    let uid: String
    var label: String { "\(name) [\(rawType)]" }
    var validUID: Bool { !uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var identity: InputIdentity? {
        guard validUID, type.kind != nil else { return nil }
        return InputIdentity(uid: uid, port: type)
    }
}

enum AudioInputIssue: Error, Equatable, LocalizedError {
    case unavailable, notDetected, unsupported, multiple, invalidUID, duplicateUID
    case unconfirmed, missingSelection, preferenceFailed, routeTimeout, invalidFormat
    var message: String {
        switch self {
        case .unavailable: return "系统未提供输入列表，请重新检测。"
        case .notDetected: return "未检测到所需输入，请检查连接后重新检测。"
        case .unsupported: return "已发现其他端口，但不支持所选输入类型。"
        case .multiple: return "检测到多个可用输入，请手动选择具体设备。"
        case .invalidUID: return "设备 UID 为空，无法验证身份。"
        case .duplicateUID: return "设备 UID 重复，无法区分输入。"
        case .unconfirmed: return "请在音源测试中选择并确认外接设备。"
        case .missingSelection: return "所选设备未连接或身份已变。续会须接回原设备。"
        case .preferenceFailed: return "系统未能设置首选输入，请检查所选设备。"
        case .routeTimeout: return "切换超时，实际输入未唯一匹配所选设备。已取消采集。"
        case .invalidFormat: return "实际输入采样率或声道数无效，请重新连接。"
        }
    }
    var errorDescription: String? { message }
}

struct AudioInventory: Equatable, Sendable {
    let ports: [AudioPortInfo]?
    var all: [AudioPortInfo] { ports ?? [] }

    func rejection(_ port: AudioPortInfo, for kind: InputKind) -> AudioInputIssue? {
        guard port.type.kind == kind else { return .unsupported }
        guard port.validUID else { return .invalidUID }
        guard all.filter({ $0.uid == port.uid }).count == 1 else { return .duplicateUID }
        return nil
    }

    func candidates(for kind: InputKind) -> [AudioPortInfo] {
        all.filter { rejection($0, for: kind) == nil }
    }

    func issue(for kind: InputKind) -> AudioInputIssue? {
        guard ports != nil else { return .unavailable }
        let matches = candidates(for: kind)
        if matches.count > 1 { return .multiple }
        if !matches.isEmpty { return nil }
        let same = all.filter { $0.type.kind == kind }
        if same.contains(where: { !$0.validUID }) { return .invalidUID }
        if !same.isEmpty { return .duplicateUID }
        return all.contains(where: { $0.type == .unsupported }) ? .unsupported : .notDetected
    }

    // A unique candidate is not consent. Never substitute a different UID or port type.
    func resolve(_ kind: InputKind, required: InputIdentity?) -> Result<AudioPortInfo, AudioInputIssue> {
        if let required {
            guard required.kind == kind else { return .failure(.missingSelection) }
            if let found = all.first(where: { $0.identity == required }) {
                if let reason = rejection(found, for: kind) { return .failure(reason) }
                return .success(found)
            }
            if let reason = issue(for: kind), reason == .invalidUID || reason == .duplicateUID {
                return .failure(reason)
            }
            return .failure(.missingSelection)
        }
        if let reason = issue(for: kind) { return .failure(reason) }
        guard kind == .microphone, let mic = candidates(for: kind).first else { return .failure(.unconfirmed) }
        return .success(mic)
    }
}
