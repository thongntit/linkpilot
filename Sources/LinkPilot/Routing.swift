import Foundation

struct Destination: Codable, Hashable {
    let bundleID: String
    var profileDirectory: String?
}

struct WebLink: Identifiable {
    let id = UUID()
    let url: URL
    let host: String
    let percentEncodedPath: String

    init?(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              let host = components.url?.host(percentEncoded: false),
              let normalized = Self.normalize(host) else { return nil }
        self.url = url
        self.host = normalized
        self.percentEncodedPath = components.percentEncodedPath
    }

    static func normalize(_ input: String) -> String? {
        var host = input.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        guard !host.isEmpty, !host.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }), !host.contains(where: { "/\\?#@%".contains($0) }) else { return nil }

        if host.contains(":") {
            var address = in6_addr()
            return host.withCString { inet_pton(AF_INET6, $0, &address) } == 1 ? host : nil
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        guard let ascii = components.url?.host(percentEncoded: true)?.lowercased(),
              ascii.utf8.count <= 253,
              ascii.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  let bytes = $0.utf8
                  return (1...63).contains(bytes.count) && bytes.first != 45 && bytes.last != 45 &&
                      bytes.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }) else { return nil }
        return ascii
    }

    static func isIPAddress(_ host: String) -> Bool {
        var address = in_addr()
        return host.contains(":") || host.withCString { inet_pton(AF_INET, $0, &address) } == 1
    }
}

struct PathMatch: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case exact, pathAndSubpaths
        var id: Self { self }
        var title: String { self == .exact ? "Exact path" : "Path and subpaths" }
    }

    var type: Kind
    var path: String

    var normalized: PathMatch? {
        guard let path = Self.canonicalPath(path) else { return nil }
        return PathMatch(type: type, path: path)
    }

    fileprivate func matches(_ percentEncodedPath: String) -> Bool {
        let input = percentEncodedPath.isEmpty ? "/" : percentEncodedPath
        guard let candidate = Self.canonicalPath(input) else { return false }
        if type == .exact { return candidate == path }
        if path == "/" { return true }
        let base = path.hasSuffix("/") && path != "//" ? String(path.dropLast()) : path
        return candidate == base || candidate.hasPrefix(base + "/")
    }

    private static let hexDigits = Array("0123456789ABCDEF".utf8)
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func canonicalPath(_ path: String) -> String? {
        guard path.unicodeScalars.first == "/", !path.unicodeScalars.contains(where: {
            $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0) ||
                $0 == "?" || $0 == "#" || $0 == "\\"
        }) else { return nil }

        let input = Array(path.utf8)
        var output: [UInt8] = []
        var index = 0
        while index < input.count {
            let byte = input[index]
            if byte == 37 {
                guard index + 2 < input.count, let high = hexValue(input[index + 1]),
                      let low = hexValue(input[index + 2]) else { return nil }
                let decoded = high * 16 + low
                // Decode unreserved characters only so an escaped slash stays inside its segment.
                if unreserved.contains(UnicodeScalar(decoded)) {
                    output.append(decoded)
                } else {
                    output.append(contentsOf: [37, hexDigits[Int(high)], hexDigits[Int(low)]])
                }
                index += 3
            } else {
                if byte < 128, CharacterSet.urlPathAllowed.contains(UnicodeScalar(byte)) {
                    output.append(byte)
                } else {
                    output.append(contentsOf: [37, hexDigits[Int(byte >> 4)], hexDigits[Int(byte & 15)]])
                }
                index += 1
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        case 97...102: byte - 87
        default: nil
        }
    }
}

struct DomainMatch: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case exact, domainAndSubdomains
        var id: Self { self }
        var title: String { self == .exact ? "Exact hostname" : "Hostname and subdomains" }
    }

    var type: Kind
    var host: String
    var path: PathMatch? = nil

    var normalized: DomainMatch? {
        guard let host = WebLink.normalize(host.trimmingCharacters(in: .whitespacesAndNewlines)),
              type == .exact || !WebLink.isIPAddress(host) else { return nil }
        let normalizedPath = path?.normalized
        guard path == nil || normalizedPath != nil else { return nil }
        return DomainMatch(type: type, host: host, path: normalizedPath)
    }

    func matches(_ link: WebLink) -> Bool {
        guard let match = normalized, match.matchesHost(link.host) else { return false }
        return match.path?.matches(link.percentEncodedPath) ?? true
    }

    fileprivate func matchesHost(_ candidate: String) -> Bool {
        candidate == host || (type == .domainAndSubdomains && candidate.hasSuffix("." + host))
    }
}

struct Rule: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var enabled = true
    var match: DomainMatch
    var destination: Destination
}

struct Preferences: Codable, Equatable {
    struct Fallback: Codable, Equatable {
        enum Kind: String, Codable { case ask, open }
        var type: Kind = .ask
        var destination: Destination?
    }

    private static let currentVersion = 2

    var version = Self.currentVersion
    var fallback = Fallback()
    var rules: [Rule] = []

    func destination(for link: WebLink) -> Destination? {
        if let rule = rules.first(where: { $0.enabled && $0.match.matches(link) }) {
            return rule.destination
        }
        return fallback.type == .open ? fallback.destination : nil
    }

    mutating func remember(_ host: String, destination: Destination) {
        guard let match = DomainMatch(type: .exact, host: host).normalized else { return }
        var rule = Rule(match: match, destination: destination)
        if let index = rules.firstIndex(where: { $0.match.normalized == match }) {
            rule.id = rules.remove(at: index).id
        }
        let lastPathRule = rules.lastIndex {
            $0.enabled && $0.match.path != nil && $0.match.normalized?.matchesHost(match.host) == true
        }
        rules.insert(rule, at: lastPathRule.map { $0 + 1 } ?? 0)
    }

    var isValid: Bool {
        version == Self.currentVersion && (fallback.type != .open || fallback.destination != nil) &&
            Set(rules.map(\.id)).count == rules.count && rules.allSatisfy { $0.match.normalized != nil }
    }

    fileprivate mutating func migrateLegacyVersion() {
        if version == 1, rules.allSatisfy({ $0.match.path == nil }) {
            version = Self.currentVersion
        }
    }
}

struct SettingsStore {
    let file: URL

    func load() throws -> Preferences {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Preferences()
        }
        var preferences = try JSONDecoder().decode(Preferences.self, from: data)
        preferences.migrateLegacyVersion()
        guard preferences.isValid else { throw StoreError.invalid }
        return preferences
    }

    func save(_ preferences: Preferences) throws {
        guard preferences.isValid else { throw StoreError.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(preferences)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    enum StoreError: Error { case invalid }
}
