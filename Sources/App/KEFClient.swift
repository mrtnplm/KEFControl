// The speaker's HTTP API, as the UI uses it (async). The power calls in main.swift stay synchronous.
// Firmware 3.x runs the web API in authMode "setData": plain writes work for source/power, volume and mute,
// but tuning (kef:eqProfile/v2) must be signed (HMAC_SHA256_AES256, see KEF.signedSet).
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

// MARK: async speaker API (UI side; the helper's power calls stay synchronous in main.swift)
enum KEF {
  /// nil for an empty or malformed host (typed by hand in defaults), instead of crashing.
  static func url(_ endpoint: String, at h: String = host, query: [URLQueryItem]? = nil) -> URL? {
    guard !h.isEmpty else { return nil }
    var c = URLComponents(); c.scheme = "http"; c.host = h; c.path = "/api/" + endpoint; c.queryItems = query
    return c.url
  }
  // One way to ask and one way to read the answer, for the async UI side (here) and the blocking power
  // path (SpeakerSync).
  static func getRequest(_ path: String, at h: String = host, timeout: TimeInterval = 3) -> URLRequest? {
    guard let u = url("getData", at: h, query: [.init(name: "path", value: path), .init(name: "roles", value: "value")]) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: timeout)
    req.cachePolicy = .reloadIgnoringLocalCacheData
    return req
  }
  static func setRequest(_ path: String, _ type: String, _ value: Any, at h: String = host, timeout: TimeInterval = 3) -> URLRequest? {
    let body: [String: Any] = ["path": path, "roles": "value", "value": ["type": type, type: value]]
    guard let u = url("setData", at: h) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: timeout)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    return req
  }
  /// `[{"type":"i32_","i32_":50}]` → 50; nil for anything else.
  static func value(from data: Data?, status: Int?) -> Any? {
    guard status == 200, let data, let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
          let first = arr.first else { return nil }
    if let t = first["type"] as? String, let v = first[t] { return v }
    return first
  }
  static func setSucceeded(_ data: Data?, status: Int?) -> Bool {
    status == 200 && !(data.flatMap { String(data: $0, encoding: .utf8) } ?? "").contains("\"error\"")
  }

  static func get(_ path: String, at h: String = host) async -> Any? {
    guard let req = getRequest(path, at: h), let (data, resp) = try? await URLSession.shared.data(for: req) else { return nil }
    return value(from: data, status: (resp as? HTTPURLResponse)?.statusCode)
  }
  @discardableResult
  static func set(_ path: String, _ type: String, _ value: Any, at h: String = host) async -> Bool {
    guard let req = setRequest(path, type, value, at: h), let (data, resp) = try? await URLSession.shared.data(for: req) else { return false }
    let ok = setSucceeded(data, status: (resp as? HTTPURLResponse)?.statusCode)
    if !ok { log("ui: set \(path) failed") }
    return ok
  }
}

/// The speaker's event queue. subscribe → queue id; poll → events, [] on a quiet timeout, nil when the
/// queue is gone or the speaker doesn't answer.
enum KEFEvents {
  static let paths = ["settings:/kef/play/physicalSource", "player:volume", "settings:/mediaPlayer/mute"]
  static func subscribe(at h: String) async -> String? {
    guard let u = KEF.url("event/modifyQueue", at: h) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: 5)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let body: [String: Any] = ["subscribe": paths.map { ["path": $0, "type": "itemWithValue"] }, "unsubscribe": [Any]()]
    req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
          let id = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? String, !id.isEmpty else { return nil }
    return id   // "{uuid}", braces included
  }
  static func poll(_ queue: String, at h: String) async -> [[String: Any]]? {
    guard let u = KEF.url("event/pollQueue", at: h, query: [.init(name: "queueId", value: queue), .init(name: "timeout", value: "25")]) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: 35)
    req.cachePolicy = .reloadIgnoringLocalCacheData
    guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
          let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
    return arr
  }
}

extension KEF {
  /// Signed write for protected paths (authMode "setData"): per-request 6-byte salt,
  /// key = SHA256(salt + web password), value AES-256-CBC encrypted, request HMAC-signed.
  /// Scheme as implemented by the Home Assistant KEF integration (EvotecIT/homeassistant-kef).
  static func signedSet(_ path: String, value: Any, at h: String = host,
                        password: String = prefs.string(forKey: "webPassword") ?? "") async -> Bool {
    func random(_ n: Int) -> Data? {
      var d = Data(count: n)
      let ok = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) } == errSecSuccess
      return ok ? d : nil
    }
    guard let salt = random(6), let iv = random(16) else { log("signed set \(path): no random bytes"); return false }
    let saltB64 = salt.base64EncodedString()
    let key = Data(SHA256.hash(data: salt + Data(password.utf8)))
    guard let plain = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]) else { return false }
    // AES-256-CBC, PKCS7, random IV prepended
    let pad = 16 - plain.count % 16
    let padded = plain + Data(repeating: UInt8(pad), count: pad)
    var out = Data(count: padded.count + 16); var moved = 0
    let st = out.withUnsafeMutableBytes { o in padded.withUnsafeBytes { p in key.withUnsafeBytes { k in iv.withUnsafeBytes { v in
      CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), 0, k.baseAddress, 32, v.baseAddress,
              p.baseAddress, padded.count, o.baseAddress, o.count, &moved) } } } }
    guard st == kCCSuccess else { return false }
    out.count = moved
    let enc = (iv + out).base64EncodedString()
    guard let pathJSON = try? JSONSerialization.data(withJSONObject: path, options: [.fragmentsAllowed, .withoutEscapingSlashes]),
          let pathStr = String(data: pathJSON, encoding: .utf8) else { return false }
    let body = "{\"path\":\(pathStr),\"role\":\"value\",\"value\":\"\(enc)\"}"
    guard let u = KEF.url("setData", at: h) else { return false }
    let url = u.absoluteString
    let ts = String(Int(Date().timeIntervalSince1970 * 1000))
    let sig = Data(HMAC<SHA256>.authenticationCode(for: Data("user.\(saltB64).\(ts).\(url).\(body)".utf8), using: SymmetricKey(data: key)))
    var req = URLRequest(url: u, timeoutInterval: 4)
    req.httpMethod = "POST"; req.httpBody = Data(body.utf8)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("HMAC_SHA256_AES256 \(Data("user".utf8).base64EncodedString()).\(saltB64).\(ts).\(sig.base64EncodedString())", forHTTPHeaderField: "Authorization")
    guard let (data, resp) = try? await URLSession.shared.data(for: req) else { log("ui: signed set \(path) failed (network)"); return false }
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    let ok = code == 200 && !(String(data: data, encoding: .utf8) ?? "").contains("\"error\"")
    if !ok { log("ui: signed set \(path) failed: HTTP \(code)\(code == 401 ? " (speaker has a web password?)" : "")") }
    return ok
  }
}

/// Blocking requests, for the power path: lock, sleep and wake decisions must finish before the Mac sleeps,
/// so they run synchronously, off the main thread (or at sleep). Everything else uses KEF's async calls.
enum SpeakerSync {
  struct Result { let status: Int?; let data: Data?; let error: Error?; let aborted: Bool }

  /// Runs a request to its end. `starting` sees the task before it starts (to be able to cancel it later)
  /// and may refuse it (a newer power decision exists): then nothing is sent.
  static func run(_ req: URLRequest, starting: (URLSessionDataTask) -> Bool = { _ in true }) -> Result {
    let sem = DispatchSemaphore(value: 0)
    var status: Int?, body: Data?, failure: Error?
    let task = URLSession.shared.dataTask(with: req) { data, resp, err in
      status = (resp as? HTTPURLResponse)?.statusCode; body = data; failure = err
      sem.signal()
    }
    guard starting(task) else { return Result(status: nil, data: nil, error: nil, aborted: true) }
    task.resume()
    sem.wait()
    return Result(status: status, data: body, error: failure, aborted: false)
  }

  /// One value (source, volume, a setting), or nil if the speaker doesn't answer within `timeout`.
  static func value(_ path: String, timeout: TimeInterval) -> Any? {
    guard let req = KEF.getRequest(path, timeout: timeout) else { return nil }
    let r = run(req)
    return KEF.value(from: r.data, status: r.status)
  }
}
