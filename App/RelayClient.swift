import Foundation
import Security

// Keep one device-only item bound to the configured service. No cloud key in defaults.
enum RelayKey {
    private struct Entry: Codable {
        let endpoint: String
        let secret: String
    }
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Asakai") + ".expression",
         kSecAttrAccount as String: "relay"]
    }

    static func read(for address: RelayAddress) throws -> String {
        var params = query
        params[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(params as CFDictionary, &result)
        guard status != errSecItemNotFound else { throw ExpressionFailure.credential }
        guard status == errSecSuccess, let data = result as? Data,
              let entry = try? JSONDecoder().decode(Entry.self, from: data) else { throw ExpressionFailure.keychain }
        guard entry.endpoint == address.base.absoluteString else { throw ExpressionFailure.credential }
        return entry.secret
    }

    static func save(_ key: String, for address: RelayAddress) throws {
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ExpressionFailure.credential }
        let data = try JSONEncoder().encode(Entry(endpoint: address.base.absoluteString, secret: key))
        let values: [String: Any] = [kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                     kSecValueData as String:data]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ExpressionFailure.keychain }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ExpressionFailure.keychain }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor RelayClient {
    static let shared = RelayClient()
    private let session: URLSession
    private var known: [String:WireAPI] = [:]

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    private func send(_ url: URL, key: String, payload: Data?, seconds: Int) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: url, timeoutInterval: Double(seconds))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let payload {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = payload
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { throw ExpressionFailure.server }
            switch http.statusCode {
            case 200..<300: break
            case 401,403: throw ExpressionFailure.credential
            case 402,429: throw ExpressionFailure.quota
            case 404,405: throw ExpressionFailure.route
            case 400,422: throw ExpressionFailure.model
            case 408,504: throw ExpressionFailure.timeout
            default: throw ExpressionFailure.server
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 1_048_576 else { throw ExpressionFailure.invalid }
                data.append(byte)
            }
            return data
        } catch let error as ExpressionFailure { throw error }
        catch let error as URLError where error.code == .timedOut { throw ExpressionFailure.timeout }
        catch {
            try Task.checkCancellation()
            throw ExpressionFailure.network
        }
    }

    func models(config: ExpressionConfig, key: String) async throws -> [String] {
        let address = try RelayAddress(config.endpoint)
        let data = try await send(address.url("models"), key: key, payload: nil, seconds: config.timeout)
        struct ListResult: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]
        }
        guard let list = try? JSONDecoder().decode(ListResult.self, from: data), !list.data.isEmpty else {
            throw ExpressionFailure.model
        }
        return Array(Set(list.data.map(\.id))).sorted()
    }

    func generate(_ input: ExpressionRequest, config: ExpressionConfig, speed: ExpressionSpeed,
                  key: String) async throws -> (String, WireAPI) {
        try await exchange(config: config, speed: speed, key: key, encode: { model, api in
            try RelayPayload.encode(input, model: model, api: api)
        }, decode: RelayPayload.decode)
    }

    func live(_ request: LiveRequest, config: ExpressionConfig, speed: ExpressionSpeed) async throws -> String {
        try Task.checkCancellation()
        let key = try RelayKey.read(for: RelayAddress(config.endpoint))
        let (result, _) = try await exchange(config: config, speed: speed, key: key, encode: { model, api in
            try request.encode(model: model, api: api)
        }, decode: RelayPayload.completedText)
        return result
    }

    func digest(_ sources: [MeetingDigest.Source], service: DigestService) async throws -> [MeetingDigest.Proposal] {
        try Task.checkCancellation()
        let key = try RelayKey.read(for: service.address)
        let (items, _) = try await exchange(config: service.config, speed: service.speed, key: key, encode: { model, api in
            try DigestService.encode(sources, model: model, api: api)
        }, decode: { data, api in
            try DigestService.decode(data, api: api, sources: sources)
        })
        return items
    }

    private func exchange<T: Sendable>(config: ExpressionConfig, speed: ExpressionSpeed, key: String,
                                       encode: (String, WireAPI) throws -> Data,
                                       decode: (Data, WireAPI) throws -> T) async throws -> (T, WireAPI) {
        let address = try RelayAddress(config.endpoint)
        let model = config.model(speed)
        let cacheKey = address.base.absoluteString + "\n" + model
        let auto = config.api == .auto
        let first = auto ? (known[cacheKey] ?? .chat) : config.api
        let choices: [WireAPI] = auto ? [first, first == .chat ? .responses : .chat] : [first]
        for api in choices {
            do {
                let body = try encode(model, api)
                let data = try await send(address.url(api.route), key: key, payload: body, seconds: config.timeout)
                let result = try decode(data, api)
                try Task.checkCancellation()
                if auto { known[cacheKey] = api }
                return (result,api)
            } catch ExpressionFailure.route where auto && api == first {
                // Only try a different path on this same service after an explicit 404/405.
                continue
            }
        }
        throw ExpressionFailure.route
    }
}
