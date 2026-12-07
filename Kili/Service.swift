import Foundation
import Security

enum SignInError: Error { case registrationAvailable }

struct LoginSession: Codable {
    struct Identity: Codable {
        let id: UUID
        let email: String?
    }
    let access_token: String
    let refresh_token: String
    let expires_at: Double
    let user: Identity
}

enum SessionVault {
    static var address: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Kili.Account",
         kSecAttrAccount as String: "ActiveSession"]
    }
    static func load() throws -> LoginSession? {
        var query = address
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KiliFailure("Unlock your iPhone to access your account.")
        }
        return try JSONDecoder().decode(LoginSession.self, from: data)
    }
    static func save(_ session: LoginSession) throws {
        let data = try JSONEncoder().encode(session)
        let changes = [kSecValueData as String: data] as CFDictionary
        var status = SecItemUpdate(address as CFDictionary, changes)
        if status == errSecItemNotFound {
            var item = address
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KiliFailure("Your sign-in could not be saved securely.") }
    }
    static func clear() throws {
        let status = SecItemDelete(address as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KiliFailure("Your saved session could not be removed.")
        }
    }
}

struct CloudConfig {
    let origin: URL
    let key: String
    static func load() throws -> CloudConfig {
        guard let file = Bundle.main.url(forResource: "Service", withExtension: "plist"),
              let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String:String],
              let raw = values["ProjectURL"], let origin = URL(string: raw), origin.scheme == "https",
              let key = values["PublishableKey"], !key.isEmpty else {
            throw KiliFailure("The service is unavailable. Please try again later.")
        }
        return CloudConfig(origin: origin, key: key)
    }
}

actor Credentials {
    private var session: LoginSession?
    private var refreshTask: Task<LoginSession,Error>?
    private var revision = 0
    init(_ session: LoginSession) { self.session = session }

    func token(_ config: CloudConfig) async throws -> String {
        guard let old = session else { throw KiliFailure("Sign in to continue.") }
        if old.expires_at > Date().timeIntervalSince1970 + 90 { return old.access_token }
        let current = revision
        let task: Task<LoginSession, Error>
        if let refreshTask { task = refreshTask }
        else {
            task = Task {
                let transport = KiliAPI(config: config, credentials: nil)
                let bytes = try await transport.call("auth/v1/token", method: "POST", query: ["grant_type":"refresh_token"], json: ["refresh_token":old.refresh_token])
                return try KiliAPI.decode(LoginSession.self, bytes)
            }
            refreshTask = task
        }
        do {
            let fresh = try await task.value
            guard current == revision, session != nil, fresh.user.id == old.user.id else { throw CancellationError() }
            try SessionVault.save(fresh)
            session = fresh
            refreshTask = nil
            return fresh.access_token
        } catch {
            if current == revision { refreshTask = nil }
            throw error
        }
    }
    func invalidate() {
        revision += 1
        refreshTask?.cancel()
        refreshTask = nil
        session = nil
    }
}

struct KiliAPI {
    let config: CloudConfig
    let credentials: Credentials?
    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            if let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) { return date }
            throw KiliFailure("A date could not be read. Refresh and try again.")
        }
        return try decoder.decode(type, from: data)
    }
    func call(_ path: String, method: String = "GET", query: [String:String] = [:],
              json: [String:Any]? = nil, data: Data? = nil, file: URL? = nil,
              contentType: String = "application/json", headers: [String:String] = [:], timeout: TimeInterval = 35) async throws -> Data {
        var components = URLComponents(url: config.origin.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name:$0.key,value:$0.value) } }
        guard let url = components.url else { throw KiliFailure("This item could not be opened.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = file == nil ? timeout : 150
        request.setValue(config.key, forHTTPHeaderField:"apikey")
        if let credentials {
            let token = try await credentials.token(config)
            request.setValue("Bearer " + token, forHTTPHeaderField:"Authorization")
        }
        request.setValue(contentType, forHTTPHeaderField:"Content-Type")
        for (name,value) in headers { request.setValue(value, forHTTPHeaderField:name) }
        if let json { request.httpBody = try JSONSerialization.data(withJSONObject:json) }
        else { request.httpBody = data }
        let result: (Data,URLResponse)
        if let file { result = try await URLSession.shared.upload(for:request,fromFile:file) }
        else { result = try await URLSession.shared.data(for:request) }
        guard let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let message = (try? JSONSerialization.jsonObject(with:result.0)) as? [String:Any]
            let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
            if path == "functions/v1/email-sign-in", status == 404,
               message?["code"] as? String == "registration_available" {
                throw SignInError.registrationAvailable
            }
            if path.hasPrefix("auth/") {
                switch message?["error_code"] as? String {
                case "invalid_credentials": throw KiliFailure("The email or password is incorrect.")
                case "user_already_exists", "email_exists": throw KiliFailure("An account already uses this email.")
                case "weak_password": throw KiliFailure("Choose a stronger password and try again.")
                case "email_not_confirmed": throw KiliFailure("Please confirm your email before signing in.")
                case "refresh_token_not_found", "session_not_found": throw KiliFailure("Your session has expired. Sign in again.")
                default: break
                }
            }
            if path.hasPrefix("functions/"), let text = message?["message"] as? String, !text.isEmpty, text.count < 220 { throw KiliFailure(text) }
            switch status {
            case 401: throw KiliFailure("Your session has expired. Sign in again.")
            case 403: throw KiliFailure("You do not have access to this action.")
            case 404: throw KiliFailure("This item is no longer available.")
            case 409: throw KiliFailure("This change has already been recorded. Refresh to see it.")
            case 413: throw KiliFailure("Choose a smaller file and try again.")
            case 429: throw KiliFailure("Please wait a moment before trying again.")
            default: throw KiliFailure("Your request could not be completed. Please try again.")
            }
        }
        return result.0
    }
    func rows<T: Decodable>(_ table:String, _ query:[String:String] = [:]) async throws -> [T] {
        var all = [T]()
        var offset = 0
        while true {
            var page = query
            page["limit"] = "200"
            page["offset"] = String(offset)
            let data = try await call("rest/v1/" + table, query:page)
            let items = try Self.decode([T].self,data)
            all.append(contentsOf:items)
            if items.count < 200 { return all }
            offset += items.count
        }
    }
    func add(_ table:String, _ json:[String:Any], ignoreDuplicates:Bool = false) async throws {
        var prefer = "return=minimal"
        if ignoreDuplicates { prefer += ",resolution=ignore-duplicates" }
        _ = try await call("rest/v1/" + table,method:"POST",json:json,headers:["Prefer":prefer])
    }
    func remove(_ table:String, _ filters:[String:String]) async throws {
        _ = try await call("rest/v1/" + table,method:"DELETE",query:filters)
    }
    func change(_ table:String, _ filters:[String:String], _ values:[String:Any]) async throws {
        _ = try await call("rest/v1/" + table,method:"PATCH",query:filters,json:values)
    }
}

