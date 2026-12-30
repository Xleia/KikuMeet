import Foundation
import CryptoKit
import Security

/// No file, directory or key is created by opening the archive or ending a meeting.
actor MeetingArchive {
    static let shared = MeetingArchive(directory: URL.applicationSupportDirectory
        .appendingPathComponent("SavedMeetings", isDirectory: true))

    enum Failure: Error { case duplicate, unavailable, invalidRecord }
    struct Entry: Identifiable, Sendable {
        let id: UUID
        let title: String
        let date: Date?
        let count: Int
    }

    private let directory: URL
    private let keyProvider: @Sendable (Bool) throws -> SymmetricKey
    private let files = FileManager.default

    init(directory: URL, keyProvider: @escaping @Sendable (Bool) throws -> SymmetricKey = {
        try MeetingArchive.deviceKey(create: $0)
    }) {
        self.directory = directory
        self.keyProvider = keyProvider
    }

    private static func deviceKey(create: Bool) throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Asakai") + ".saved-meetings",
            kSecAttrAccount as String: "local-v1",
            kSecAttrSynchronizable as String: false
        ]
        var read = query
        read[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &value)
        if status == errSecSuccess, let data = value as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard create, status == errSecItemNotFound else { throw Failure.unavailable }
        let key = SymmetricKey(size: .bits256)
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
        return key
    }

    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("kmeet")
    }

    private func ids() throws -> [UUID] {
        do {
            return try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .compactMap { item in
                    guard item.pathExtension == "kmeet",
                          let id = UUID(uuidString: item.deletingPathExtension().lastPathComponent),
                          item.lastPathComponent == url(id).lastPathComponent else { return nil }
                    return id
                }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
    }

    private func excludeFromBackup(_ location: URL) throws {
        var target = location
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
        target.removeAllCachedResourceValues()
        guard try target.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        else { throw Failure.unavailable }
    }

    func save(_ meeting: SavedMeeting) throws {
        guard meeting.version == 1, !meeting.lines.isEmpty else { throw Failure.invalidRecord }
        let existing = try ids()
        let target = url(meeting.id)
        guard !existing.contains(meeting.id), !files.fileExists(atPath: target.path) else { throw Failure.duplicate }
        // Never replace a missing device key when previous records still exist.
        let key = try keyProvider(existing.isEmpty)
        let encoded = try JSONEncoder().encode(meeting)
        guard let data = try AES.GCM.seal(encoded, using: key).combined else { throw Failure.unavailable }
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try excludeFromBackup(directory)
        // Only sealed data reaches the filesystem. The actor serializes all writes.
        try data.write(to: target, options: [.atomic, .completeFileProtection])
        do {
            try excludeFromBackup(target)
            // Only a physical device enforces iOS Data Protection at lock time.
            #if !targetEnvironment(simulator)
            let protection = try files.attributesOfItem(atPath: target.path)[.protectionKey]
            guard protection as? FileProtectionType == .complete ||
                    protection as? String == FileProtectionType.complete.rawValue else { throw Failure.unavailable }
            #endif
            guard try decode(meeting.id, key: key) == meeting else { throw Failure.unavailable }
        } catch {
            try? files.removeItem(at: target)
            throw error
        }
    }

    private func decode(_ id: UUID, key: SymmetricKey) throws -> SavedMeeting {
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url(id)))
        let data = try AES.GCM.open(box, using: key)
        let meeting = try JSONDecoder().decode(SavedMeeting.self, from: data)
        guard meeting.id == id, meeting.version == 1, !meeting.lines.isEmpty,
              meeting.lines.allSatisfy({ $0.startUS >= 0 }) else { throw Failure.invalidRecord }
        return meeting
    }

    func load(_ id: UUID) throws -> SavedMeeting {
        try decode(id, key: keyProvider(false))
    }

    /// Search one file at a time. No plaintext index or transcript cache.
    func entries(query: String = "", day: Date? = nil) throws -> [Entry] {
        let ids = try ids()
        guard !ids.isEmpty else { return [] }
        let key = try keyProvider(false)
        var results = [Entry]()
        for id in ids {
            try Task.checkCancellation()
            do {
                let meeting = try decode(id, key: key)
                if meeting.matches(query, day: day) {
                    results.append(Entry(id: id, title: meeting.title, date: meeting.startedAt, count: meeting.lines.count))
                }
            } catch {
                if day == nil && query.isEmpty {
                    results.append(Entry(id: id, title: "无法读取的记录", date: nil, count: 0))
                }
            }
        }
        return results.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Only the IDs shown at confirmation time, never the whole directory.
    func delete(_ confirmed: [UUID]) throws {
        for id in confirmed { try files.removeItem(at: url(id)) }
    }
}
