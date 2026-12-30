import Foundation
import CryptoKit

struct PulseVersion: Comparable, Equatable {
    let components: [Int]
    init?(_ value: String) {
        let raw = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              parts.allSatisfy({ Int($0) != nil }) else { return nil }
        components = parts.map { Int($0)! }
    }
    static func == (lhs: Self, rhs: Self) -> Bool { !(lhs < rhs) && !(rhs < lhs) }
    static func < (lhs: Self, rhs: Self) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let a = index < lhs.components.count ? lhs.components[index] : 0
            let b = index < rhs.components.count ? rhs.components[index] : 0
            if a != b { return a < b }
        }
        return false
    }
}

struct PulseRepository: Equatable {
    static let defaultName = "harrychen501-debug/Garman"
    static let appID = "io.github.harrychen501-debug.Garmean"
    static let appName = "Garmean.app"
    static let assetName = "Garmean-macOS-arm64.zip"
    var slug: String { Self.defaultName }
    static let projectURL = URL(string: "https://github.com/" + defaultName)!
    var url: URL { Self.projectURL }
    var latestURL: URL { URL(string: "https://api.github.com/repos/\(slug)/releases/latest")! }

    // No user preference, mirror or legacy fork can change the trusted origin.
    init?(_ input: String) {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = Self.projectURL.absoluteString
        guard [Self.defaultName, base, base + "/", base + ".git"].contains(name) else { return nil }
    }
    func permitsReleaseURL(_ candidate: URL, tag: String) -> Bool {
        PulseVersion(tag) != nil && candidate.absoluteString == "\(url.absoluteString)/releases/tag/\(tag)"
    }
}

struct PulseReleaseAsset: Decodable {
    let name: String
    let size: Int
    let digest: String?
    let browserDownloadURL: URL
    enum CodingKeys: String, CodingKey { case name, size, digest; case browserDownloadURL = "browser_download_url" }
    var sha256: String? {
        guard let digest, digest.hasPrefix("sha256:") else { return nil }
        let value = String(digest.dropFirst(7)).lowercased()
        return value.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) } ? value : nil
    }
}

struct PulseRelease: Decodable {
    let tagName: String
    let htmlURL: URL
    let body: String?
    let draft: Bool
    let prerelease: Bool
    let assets: [PulseReleaseAsset]
    enum CodingKeys: String, CodingKey { case body, draft, prerelease, assets; case tagName = "tag_name"; case htmlURL = "html_url" }
    var version: PulseVersion? { PulseVersion(tagName) }
    func asset(repository: PulseRepository, architecture: String) -> PulseReleaseAsset? {
        guard !draft, !prerelease, architecture == "arm64",
              repository.permitsReleaseURL(htmlURL, tag: tagName) else { return nil }
        let matches = assets.filter { $0.name == PulseRepository.assetName }
        guard matches.count == 1, let item = matches.first, (1...100_000_000).contains(item.size),
              item.sha256 != nil,
              item.browserDownloadURL.absoluteString == "\(repository.url.absoluteString)/releases/download/\(tagName)/\(item.name)"
        else { return nil }
        return item
    }
}

/// NWPathMonitor can repeat "satisfied" for a Wi-Fi parameter change.
/// Check on first connectivity and real restorations, not on each callback.
struct PulseUpdateSchedule: Sendable {
    private(set) var online=false
    private(set) var pending=false
    private var attemptedAt:Date?
    private var blockedUntil:Date?

    mutating func network(_ connected:Bool) {
        if !online && connected {pending=true}
        online=connected
    }
    mutating func start(at now:Date, lastSuccess:Date?, enabled:Bool, busy:Bool)->Bool {
        guard enabled,online,!busy else {return false}
        if let until=blockedUntil, until>now && until.timeIntervalSince(now)<=3600 {return false}
        if let previous=attemptedAt {
            let elapsed=now.timeIntervalSince(previous)
            if elapsed>=0 && elapsed<60 {return false}
        }
        if !pending,let success=lastSuccess {
            let age=now.timeIntervalSince(success)
            if age>=0 && age<43_200 {return false}
        }
        pending=false;attemptedAt=now
        return true
    }
    mutating func retry(at now:Date, after seconds:TimeInterval) {
        pending=true
        blockedUntil=now.addingTimeInterval(min(3600,max(60,seconds)))
    }
    mutating func succeeded() {blockedUntil=nil}
}

enum PulseUpdatePolicy {
    static func permitsRedirect(_ url: URL, originalURL: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil, url.fragment == nil else { return false }
        return url.absoluteString == originalURL.absoluteString ||
            ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host ?? "")
    }
    static func archivePathIsSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.contains(".."), !components.contains("."), !components.dropLast().contains("") else { return false }
        return components.first == Substring(PulseRepository.appName) && components.count > 1
    }
    static func productionSignature(_ lines:[String], team:String)->Bool {
        guard team.range(of:"^[A-Z0-9]{10}$",options:.regularExpression) != nil,
              lines.contains("TeamIdentifier="+team),
              let issuer=lines.first(where:{$0.hasPrefix("Authority=")}),
              issuer.hasPrefix("Authority=Developer ID Application: "),
              issuer.hasSuffix(" ("+team+")"),
              lines.contains(where:{$0.hasPrefix("Timestamp=") && !$0.dropFirst(10).isEmpty && !$0.hasSuffix("=none")}),
              lines.contains(where:{$0.hasPrefix("CodeDirectory ") && $0.contains("flags=") && $0.contains("runtime")}) else {return false}
        return !lines.contains("Signature=adhoc")
    }
    static func fileDigest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
        var hasher = SHA256()
        while let block = try file.read(upToCount: 1_048_576), !block.isEmpty { hasher.update(data: block) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
