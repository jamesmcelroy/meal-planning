import Foundation
import Security

// Talks to the family's Firebase project over its REST APIs (no Firebase SDK):
// Firebase Auth for the family sign-in, Firestore for the shared data.
// The same account and rules as the website and the Mac app.

enum Config {
    static let apiKey = "AIzaSyBLpsV35I89sb8tqeuDhNsAqKWE6zU3_n4"   // public web key; the rules do the protecting
    static let projectID = "family-dinners-d940f"
    static let familyEmail = "family@family-dinners-d940f.firebaseapp.com"
    static let site = URL(string: "https://jamesmcelroy.github.io/meal-planning/")!
    static let referer = "https://jamesmcelroy.github.io/"
}

struct BackendError: LocalizedError {
    let message: String
    var status = 0
    var errorDescription: String? { message }
}

// MARK: - Keychain (keeps the sign-in between launches)

enum Keychain {
    static let service = "info.jamesmcelroy.familydinners.shopping"
    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func set(_ value: String?, for key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        guard let value else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: - HTTP

enum HTTP {
    static func json(_ request: URLRequest) async throws -> (Any, Int) {
        var r = request
        r.setValue(Config.referer, forHTTPHeaderField: "Referer")
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = data.isEmpty ? [String: Any]() : try JSONSerialization.jsonObject(with: data)
        if status >= 400 {
            let msg = ((body as? [String: Any])?["error"] as? [String: Any])?["message"] as? String
            throw BackendError(message: msg ?? "The server answered \(status).", status: status)
        }
        return (body, status)
    }
    static func post(_ url: URL, json: Any, token: String? = nil) async throws -> Any {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        r.httpBody = try JSONSerialization.data(withJSONObject: json)
        return try await Self.json(r).0
    }
}

// MARK: - Sign-in

actor FamilyAuth {
    private var idToken: String?
    private var expires = Date.distantPast
    private var refreshToken: String?

    init() { refreshToken = Keychain.get("refreshToken") }

    var isSignedIn: Bool { refreshToken != nil }

    func signIn(password: String) async throws {
        let url = URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=\(Config.apiKey)")!
        do {
            let r = try await HTTP.post(url, json: ["email": Config.familyEmail, "password": password, "returnSecureToken": true] as [String: Any])
            try accept(r as? [String: Any], id: "idToken", refresh: "refreshToken", expires: "expiresIn")
        } catch let e as BackendError where e.status == 400 && e.message.contains("INVALID") {
            throw BackendError(message: "That password didn't work.")
        }
    }

    func signOut() {
        idToken = nil; refreshToken = nil; expires = .distantPast
        Keychain.set(nil, for: "refreshToken")
    }

    /// A current ID token, refreshed when it's within a minute of expiring.
    func token(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let idToken, expires.timeIntervalSinceNow > 60 { return idToken }
        guard let refreshToken else { throw BackendError(message: "Signed out.") }
        var r = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(Config.apiKey)")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let enc = refreshToken.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? refreshToken
        r.httpBody = Data("grant_type=refresh_token&refresh_token=\(enc)".utf8)
        let (body, _) = try await HTTP.json(r)
        try accept(body as? [String: Any], id: "id_token", refresh: "refresh_token", expires: "expires_in")
        return idToken!
    }

    private func accept(_ d: [String: Any]?, id: String, refresh: String, expires e: String) throws {
        guard let d, let t = d[id] as? String, let rt = d[refresh] as? String else {
            throw BackendError(message: "Sign-in failed.")
        }
        idToken = t
        refreshToken = rt
        expires = Date().addingTimeInterval(Double(d[e] as? String ?? "3600") ?? 3600)
        Keychain.set(rt, for: "refreshToken")
    }
}

// MARK: - Firestore values

enum FS {
    static func decode(_ v: [String: Any]) -> Any? {
        if let s = v["stringValue"] as? String { return s }
        if let b = v["booleanValue"] as? Bool { return b }
        if let i = v["integerValue"] as? String { return Int(i) }
        if let d = v["doubleValue"] as? Double { return d }
        if let t = v["timestampValue"] as? String { return t }
        if v["nullValue"] != nil { return nil }
        if let m = v["mapValue"] as? [String: Any] { return fields(m["fields"] as? [String: Any] ?? [:]) }
        if let a = v["arrayValue"] as? [String: Any] {
            return (a["values"] as? [[String: Any]] ?? []).compactMap(decode)
        }
        return nil
    }
    static func fields(_ f: [String: Any]) -> [String: Any] {
        f.compactMapValues { ($0 as? [String: Any]).flatMap(decode) }
    }
    static func encode(_ v: Any) -> [String: Any] {
        switch v {
        case let s as String: return ["stringValue": s]
        case let b as Bool: return ["booleanValue": b]
        case let i as Int: return ["integerValue": String(i)]
        case let d as Double: return ["doubleValue": d]
        case let m as [String: Any]: return ["mapValue": ["fields": m.mapValues(encode)]]
        case let a as [Any]: return ["arrayValue": ["values": a.map(encode)]]
        default: return ["nullValue": NSNull()]
        }
    }
    /// A field path segment: plain names as-is, anything else in backticks.
    static func segment(_ s: String) -> String {
        if s.range(of: #"^[A-Za-z_][A-Za-z_0-9]*$"#, options: .regularExpression) != nil { return s }
        return "`" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "`", with: "\\`") + "`"
    }
}

/// One change to a document, sent with others in a single commit.
struct FSWrite {
    var json: [String: Any]

    /// Sets (or, with nil, deletes) individual fields, leaving the rest of the document alone.
    /// Each path is a list of map keys: ["items", "chicken thigh"].
    static func update(_ doc: String, _ changes: [([String], Any?)]) -> FSWrite {
        var fields: [String: Any] = [:]
        var mask: [String] = []
        for (path, value) in changes {
            mask.append(path.map(FS.segment).joined(separator: "."))
            guard let value else { continue }
            fields = insert(value, at: path[...], into: fields)
        }
        let update: [String: Any] = ["name": Firestore.name(doc), "fields": fields]
        return FSWrite(json: ["update": update, "updateMask": ["fieldPaths": mask]])
    }
    private static func insert(_ value: Any, at path: ArraySlice<String>, into fields: [String: Any]) -> [String: Any] {
        var f = fields
        guard let first = path.first else { return f }
        if path.count == 1 { f[first] = FS.encode(value); return f }
        let inner = ((f[first] as? [String: Any])?["mapValue"] as? [String: Any])?["fields"] as? [String: Any] ?? [:]
        f[first] = ["mapValue": ["fields": insert(value, at: path.dropFirst(), into: inner)]]
        return f
    }

    /// Adds or removes strings in an array field without touching other entries.
    static func array(_ doc: String, _ field: String, add: [String] = [], remove: [String] = []) -> FSWrite {
        var t: [[String: Any]] = []
        if !add.isEmpty { t.append(["fieldPath": FS.segment(field), "appendMissingElements": ["values": add.map(FS.encode)]]) }
        if !remove.isEmpty { t.append(["fieldPath": FS.segment(field), "removeAllFromArray": ["values": remove.map(FS.encode)]]) }
        let transform: [String: Any] = ["document": Firestore.name(doc), "fieldTransforms": t]
        return FSWrite(json: ["transform": transform])
    }

    static func delete(_ doc: String) -> FSWrite { FSWrite(json: ["delete": Firestore.name(doc)]) }
}

// MARK: - Firestore

struct Firestore {
    let auth: FamilyAuth
    static let root = "projects/\(Config.projectID)/databases/(default)/documents"
    static func name(_ doc: String) -> String { root + "/" + doc }
    private static let api = "https://firestore.googleapis.com/v1/"

    private func send(_ method: String, _ path: String, body: Any? = nil, retry: Bool = true) async throws -> Any {
        var r = URLRequest(url: URL(string: Self.api + path)!)
        r.httpMethod = method
        let token = try await auth.token()
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        do {
            return try await HTTP.json(r).0
        } catch let e as BackendError where retry && e.status == 401 {
            _ = try await auth.token(forceRefresh: true)
            return try await send(method, path, body: body, retry: false)
        }
    }

    /// A document's fields, or nil if it doesn't exist.
    func get(_ doc: String) async throws -> [String: Any]? {
        do {
            let r = try await send("GET", Self.root + "/" + doc) as? [String: Any]
            return FS.fields(r?["fields"] as? [String: Any] ?? [:])
        } catch let e as BackendError where e.status == 404 {
            return nil
        }
    }

    /// Every document in a collection, by id.
    func list(_ collection: String) async throws -> [(id: String, fields: [String: Any])] {
        var out: [(String, [String: Any])] = []
        var pageToken: String?
        repeat {
            var path = Self.root + "/" + collection + "?pageSize=300"
            if let pageToken { path += "&pageToken=" + (pageToken.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? pageToken) }
            let r = try await send("GET", path) as? [String: Any] ?? [:]
            for d in r["documents"] as? [[String: Any]] ?? [] {
                let id = (d["name"] as? String ?? "").components(separatedBy: "/").last ?? ""
                out.append((id, FS.fields(d["fields"] as? [String: Any] ?? [:])))
            }
            pageToken = r["nextPageToken"] as? String
        } while pageToken != nil
        return out
    }

    /// Several documents at once; missing ones are left out.
    func batchGet(_ docs: [String]) async throws -> [String: [String: Any]] {
        guard !docs.isEmpty else { return [:] }
        let r = try await send("POST", Self.root + ":batchGet", body: ["documents": docs.map(Self.name)]) as? [[String: Any]] ?? []
        var out: [String: [String: Any]] = [:]
        for entry in r {
            guard let found = entry["found"] as? [String: Any], let name = found["name"] as? String else { continue }
            let doc = String(name.dropFirst(Self.root.count + 1))
            out[doc] = FS.fields(found["fields"] as? [String: Any] ?? [:])
        }
        return out
    }

    func commit(_ writes: [FSWrite]) async throws {
        guard !writes.isEmpty else { return }
        _ = try await send("POST", Self.root + ":commit", body: ["writes": writes.map(\.json)])
    }
}

extension FSWrite {
    /// Writes a whole document. With replace false it must not exist yet.
    static func create(_ doc: String, _ fields: [String: Any], replace: Bool = false) -> FSWrite {
        let update: [String: Any] = ["name": Firestore.name(doc), "fields": fields.mapValues(FS.encode)]
        var json: [String: Any] = ["update": update]
        if !replace { json["currentDocument"] = ["exists": false] }
        return FSWrite(json: json)
    }
}
