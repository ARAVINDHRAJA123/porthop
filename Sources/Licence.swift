import Foundation
import CryptoKit

/// PortHop Pro licences. A key is signed offline with the publisher's Ed25519 key (make_licence.py) and checked here with
/// the public half built into the app, so there is no activation server and nothing is sent anywhere. The Windows app
/// reads the same keys (windows/core/licence.js).
///
///     PORTHOP-<payload>.<signature>     both base64url
///     payload = {"e":"<first 32 hex of SHA-256 of the email>","ed":"pro","i":"2026-12-11","u":"2027-12-11","v":1}
///
/// "u" is when the year of updates ends: Pro stays on in every PortHop released up to that day.
enum Licence {
    struct Info: Equatable {
        var edition: String
        var updatesUntil: String
        var issued: String
        var emailHash: String
    }
    enum Check: Equatable {
        case none
        case valid(Info)
        case updatesEnded(Info)
        case invalid(String)
        var isPro: Bool { if case .valid = self { return true }; return false }
    }

    static let prefix = "PORTHOP-"
    static let price = "₹999 in India or US$19 elsewhere, paid once, with a year of updates"
    static let buyURL = URL(string: "https://github.com/ARAVINDHRAJA123/porthop#porthop-pro")!
    static let faqURL = URL(string: "https://github.com/ARAVINDHRAJA123/porthop/blob/main/docs/FAQ.md")!

    /// What Pro adds. Copying, albums, search, the spyware check and the phone report stay free.
    static let features = [
        ("Vault", "Backs up every photo and video to your drive, once, and keeps each day's version"),
        ("Tune-up", "Measures an Android phone, switches off ad and extra apps, and undoes it in one click"),
        ("Hops on plug-in", "Saved hops that run by themselves when the phone is plugged in"),
        ("Chat export", "Messages and WhatsApp conversations as web pages and PDF"),
        ("Screen recording", "Records the phone's screen to a movie"),
        ("Copy reports", "A spreadsheet of every copy: what landed, what didn't and why"),
    ]

    static func emailHash(_ email: String) -> String {
        let d = SHA256.hash(data: Data(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8))
        return String(d.map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    static func base64url(_ s: Substring) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    /// Checks a key against the public key, for an app built on `buildDate` (yyyy-MM-dd).
    static func check(_ key: String?, publicKey: Data?, buildDate: String) -> Check {
        guard let raw = key?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return .none }
        let compact = raw.filter { !$0.isWhitespace }
        guard compact.hasPrefix(prefix) else { return .invalid("That isn't a PortHop licence key. It starts with PORTHOP-.") }
        let body = compact.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard body.count == 2, let payload = base64url(body[0]), let sig = base64url(body[1]), sig.count == 64 else {
            return .invalid("That licence key is incomplete. Copy all of it, from PORTHOP- to the end.")
        }
        guard let pub = publicKey, let k = try? Curve25519.Signing.PublicKey(rawRepresentation: pub), k.isValidSignature(sig, for: payload) else {
            return .invalid("That licence key isn't valid. Check it was copied exactly.")
        }
        guard let j = try? JSONSerialization.jsonObject(with: payload) as? [String: Any], (j["v"] as? Int) == 1,
              let ed = j["ed"] as? String, let u = j["u"] as? String, let i = j["i"] as? String else {
            return .invalid("This licence key is for a newer PortHop. Update PortHop first.")
        }
        let info = Info(edition: ed, updatesUntil: u, issued: i, emailHash: j["e"] as? String ?? "")
        guard ed == "pro" else { return .invalid("This licence key is for another edition.") }
        return buildDate <= u ? .valid(info) : .updatesEnded(info)
    }

    // MARK: This copy of PortHop

    /// The public key built into the app (Info.plist PortHopLicenceKey). UI test builds may use PORTHOP_LICENCE_KEY instead.
    static func publicKey(info: [String: Any]? = Bundle.main.infoDictionary) -> Data? {
        if uiTestBuild, let k = testEnv("LICENCE_KEY"), let d = Data(base64Encoded: k), d.count == 32 { return d }
        guard let s = info?["PortHopLicenceKey"] as? String, let d = Data(base64Encoded: s), d.count == 32 else { return nil }
        return d
    }

    /// The day this build was made (Info.plist PortHopBuildDate, written by build.sh); today when it's missing.
    static func buildDate(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        if uiTestBuild, let d = testEnv("BUILD_DATE"), d.count == 10 { return d }
        if let s = info?["PortHopBuildDate"] as? String, s.count == 10 { return s }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// Where the key is kept: shared by the app and the porthop command line.
    static var file: URL {
        if uiTestBuild, let dir = testEnv("LICENCE_DIR") { return URL(fileURLWithPath: dir).appendingPathComponent("licence.txt") }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PortHop/licence.txt")
    }

    static func load() -> String? { try? String(contentsOf: file, encoding: .utf8) }

    static func save(_ key: String) -> Bool {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? key.trimmingCharacters(in: .whitespacesAndNewlines).write(to: file, atomically: true, encoding: .utf8)) != nil
    }

    static func remove() { try? FileManager.default.removeItem(at: file) }

    static func current(info: [String: Any]? = Bundle.main.infoDictionary) -> Check {
        check(load(), publicKey: publicKey(info: info), buildDate: buildDate(info: info))
    }

    static func describe(_ c: Check) -> String {
        switch c {
        case .none: return "PortHop Free"
        case .valid(let i): return "PortHop Pro · updates until \(readable(i.updatesUntil))"
        case .updatesEnded(let i): return "Your Pro year of updates ended on \(readable(i.updatesUntil)). This version came out after that, so Pro is off in it; earlier versions keep Pro."
        case .invalid(let why): return why
        }
    }

    static func readable(_ ymd: String) -> String {
        let p = DateFormatter(); p.locale = Locale(identifier: "en_US_POSIX"); p.dateFormat = "yyyy-MM-dd"
        guard let d = p.date(from: ymd) else { return ymd }
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none
        return f.string(from: d)
    }
}
