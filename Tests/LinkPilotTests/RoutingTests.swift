import Foundation
import XCTest
@testable import LinkPilot

final class RoutingTests: XCTestCase {
    private let personal = Destination(bundleID: "com.google.Chrome", profileDirectory: "Default")
    private let work = Destination(bundleID: "com.google.Chrome", profileDirectory: "Profile 1")

    func testWebLinkNormalizesOnlyTheHost() throws {
        let input = try XCTUnwrap(URL(string: "https://BÜCHER.example.:8443/p%2Fread?next=%2fhome#Section"))
        let link = try XCTUnwrap(WebLink(input))
        XCTAssertEqual(link.host, "xn--bcher-kva.example")
        XCTAssertEqual(link.url.absoluteString, input.absoluteString)
        XCTAssertEqual(WebLink.normalize("bücher.example"), link.host)
        XCTAssertEqual(WebLink(URL(string: "http://[::1]:8000")!)?.host, "::1")
        XCTAssertNil(WebLink(URL(string: "file:///tmp/test")!))
        XCTAssertNil(WebLink(URL(string: "https:///path")!))
        XCTAssertNil(WebLink.normalize("example..com"))
    }

    func testRoutesRespectOrderingAndSubdomainBoundary() throws {
        let domain = DomainMatch(type: .domainAndSubdomains, host: "EXAMPLE.com.")
        let exact = DomainMatch(type: .exact, host: "docs.example.com")
        var preferences = Preferences(fallback: .init(type: .open, destination: personal), rules: [
            Rule(enabled: false, match: exact, destination: personal),
            Rule(match: domain, destination: work),
            Rule(match: exact, destination: personal),
        ])
        XCTAssertEqual(preferences.destination(for: try webLink("https://example.com/")), work)
        XCTAssertEqual(preferences.destination(for: try webLink("https://docs.example.com/guide")), work)
        XCTAssertEqual(preferences.destination(for: try webLink("https://falseexample.com/")), personal)
        XCTAssertEqual(preferences.destination(for: try webLink("https://example.com.other/")), personal)
        XCTAssertNil(DomainMatch(type: .domainAndSubdomains, host: "127.0.0.1").normalized)
        preferences.remember("docs.example.com", destination: personal)
        XCTAssertEqual(preferences.rules.count, 3)
        XCTAssertEqual(preferences.destination(for: try webLink("https://docs.example.com/guide")), personal)
        XCTAssertEqual(preferences.destination(for: try webLink("https://other.example.com/")), work)
    }

    func testExactPathUsesOnlyTheCaseSensitivePathname() throws {
        let match = DomainMatch(type: .exact, host: "example.com", path: .init(type: .exact, path: "/Work/"))
        let link = try webLink("https://example.com:8443/Work/?next=/other#section")
        XCTAssertTrue(match.matches(link))
        XCTAssertEqual(link.url.absoluteString, "https://example.com:8443/Work/?next=/other#section")
        for address in [
            "https://example.com/work/", "https://example.com/Work", "https://example.com/Work/child",
            "https://example.com/elsewhere?next=/Work/#/Work/", "https://inner.example.com/Work/",
        ] {
            XCTAssertFalse(match.matches(try webLink(address)), address)
        }
        let root = DomainMatch(type: .exact, host: "example.com", path: .init(type: .exact, path: "/"))
        XCTAssertTrue(root.matches(try webLink("https://example.com?next=/Work/")))
        XCTAssertFalse(root.matches(try webLink("https://example.com/Work/")))
    }

    func testSubpathsRespectSegmentBoundaries() throws {
        for path in ["/work", "/work/"] {
            let match = DomainMatch(type: .domainAndSubdomains, host: "example.com",
                                    path: .init(type: .pathAndSubpaths, path: path))
            for address in [
                "https://example.com/work", "https://example.com/work/", "https://docs.example.com/work/child",
                "https://example.com/work/reports%2fdecember",
            ] {
                XCTAssertTrue(match.matches(try webLink(address)), address)
            }
            for address in [
                "https://example.com/workshop", "https://example.com/Work/child",
                "https://example.com/work%2fchild", "https://example.com/elsewhere/work",
                "https://falseexample.com/work",
            ] {
                XCTAssertFalse(match.matches(try webLink(address)), address)
            }
        }
        let root = DomainMatch(type: .exact, host: "example.com", path: .init(type: .pathAndSubpaths, path: "/"))
        XCTAssertTrue(root.matches(try webLink("https://example.com")))
        XCTAssertTrue(root.matches(try webLink("https://example.com/work/child")))
    }

    func testPathNormalizationPreservesEncodedDelimiters() throws {
        let match = DomainMatch(type: .exact, host: " EXAMPLE.COM. ",
                                path: .init(type: .exact, path: "/café menu/%7e/%2f/%3f%23"))
        XCTAssertEqual(match.normalized?.host, "example.com")
        XCTAssertEqual(match.normalized?.path?.path, "/caf%C3%A9%20menu/~/%2F/%3F%23")
        XCTAssertTrue(match.matches(try webLink("https://example.com/caf%c3%a9%20menu/~/%2f/%3F%23")))
        XCTAssertFalse(match.matches(try webLink("https://example.com/caf%C3%A9%20menu/~///%3F%23")))
        for malformed in ["", "work", "/work?query", "/work#fragment", "/work\\child", "/work\n", "/work%", "/%G0"] {
            let match = DomainMatch(type: .exact, host: "example.com", path: .init(type: .exact, path: malformed))
            XCTAssertNil(match.normalized, malformed)
            XCTAssertFalse(match.matches(try webLink("https://example.com/work")), malformed)
        }
    }

    func testRememberPreservesMatchingPathRulesAndUpdatesHostOnlyRule() throws {
        let site = DomainMatch(type: .exact, host: "docs.example.com")
        let scoped = Rule(match: DomainMatch(type: .domainAndSubdomains, host: "example.com",
                                             path: .init(type: .pathAndSubpaths, path: "/work")), destination: work)
        let exact = Rule(match: DomainMatch(type: .exact, host: "docs.example.com",
                                            path: .init(type: .exact, path: "/private")), destination: work)
        let disabled = Rule(enabled: false, match: exact.match, destination: work)
        let otherHost = Rule(match: DomainMatch(type: .exact, host: "elsewhere.example.com", path: exact.match.path),
                             destination: work)
        let old = Rule(match: site, destination: work)
        var preferences = Preferences(rules: [old, scoped, exact, disabled, otherHost])
        let workLink = try webLink("https://docs.example.com/work/report")
        let privateLink = try webLink("https://docs.example.com/private")
        let homepage = try webLink("https://docs.example.com/")

        preferences.rules[0].destination = personal
        XCTAssertEqual(preferences.destination(for: workLink), personal)
        preferences.remember("DOCS.example.com.", destination: personal)
        XCTAssertEqual(preferences.rules.map(\.id), [scoped.id, exact.id, old.id, disabled.id, otherHost.id])
        XCTAssertEqual(preferences.destination(for: workLink), work)
        XCTAssertEqual(preferences.destination(for: privateLink), work)
        XCTAssertEqual(preferences.destination(for: homepage), personal)
    }

    @MainActor
    func testPickerQueuesEarlyLinksAndUnavailableDestination() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(file: directory.appending(path: "settings.json"))
        let unavailable = Destination(bundleID: "com.google.Chrome", profileDirectory: UUID().uuidString)
        let preferences = Preferences(fallback: .init(type: .open, destination: unavailable))
        try store.save(preferences)
        let coordinator = LinkCoordinator(store: store)
        let shown = expectation(description: "Presented the first queued link")
        coordinator.showPicker = { shown.fulfill() }
        coordinator.receive([
            URL(string: "file:///tmp/discard")!,
            URL(string: "https://example.com/first")!,
            URL(string: "http://example.com/second")!,
        ])
        XCTAssertNil(coordinator.pickerLink)
        coordinator.start()
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertEqual(coordinator.pickerLink?.url.path, "/first")
        XCTAssertNotNil(coordinator.pickerMessage)
        coordinator.showPicker = nil
        coordinator.finishPicker()
        XCTAssertEqual(coordinator.pickerLink?.url.path, "/second")
        XCTAssertNotNil(coordinator.pickerMessage)
        coordinator.finishPicker()
        XCTAssertNil(coordinator.pickerLink)
    }

    @MainActor
    func testIncomingLinksUseThePathnameRule() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(file: directory.appending(path: "settings.json"))
        let match = DomainMatch(type: .exact, host: "example.com", path: .init(type: .pathAndSubpaths, path: "/work"))
        let unavailable = Destination(bundleID: "io.hiraism.LinkPilotTests.Unavailable")
        try store.save(Preferences(rules: [Rule(match: match, destination: unavailable)]))
        let coordinator = LinkCoordinator(store: store)
        let shown = expectation(description: "Presented the link with an unavailable path destination")
        coordinator.showPicker = { shown.fulfill() }
        coordinator.start()
        coordinator.receive([
            try webLink("https://example.com/work/doc?tab=1").url,
            try webLink("https://example.com/workshop").url,
        ])
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertEqual(coordinator.pickerLink?.url.path, "/work/doc")
        XCTAssertNotNil(coordinator.pickerMessage)
        coordinator.showPicker = nil
        coordinator.finishPicker()
        XCTAssertEqual(coordinator.pickerLink?.url.path, "/workshop")
        XCTAssertNil(coordinator.pickerMessage)
    }

    func testSettingsRoundTripAndRejectInvalidVersions() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(file: directory.appending(path: "settings.json"))
        XCTAssertEqual(try store.load().version, 2)
        var preferences = Preferences(rules: [
            Rule(match: DomainMatch(type: .exact, host: "example.com", path: .init(type: .exact, path: "/work")),
                 destination: work),
        ])
        try store.save(preferences)
        XCTAssertEqual(try store.load(), preferences)

        preferences.version = 3
        let futureData = try JSONEncoder().encode(preferences)
        try futureData.write(to: store.file)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.save(preferences))
        XCTAssertEqual(try Data(contentsOf: store.file), futureData)
    }

    func testLegacySettingsMigrateInMemoryAndRejectPathRules() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = SettingsStore(file: directory.appending(path: "settings.json"))
        let legacyData = Data("""
            {
                "version": 1,
                "fallback": {"type": "ask"},
                "rules": [{
                    "id": "legacy",
                    "enabled": true,
                    "match": {"type": "exact", "host": "example.com"},
                    "destination": {"bundleID": "com.google.Chrome", "profileDirectory": "Default"}
                }]
            }
            """.utf8)
        try legacyData.write(to: store.file)
        var migrated = try store.load()
        XCTAssertEqual(migrated.version, 2)
        XCTAssertNil(migrated.rules.first?.match.path)
        XCTAssertEqual(migrated.destination(for: try webLink("https://example.com/any/path")), personal)
        XCTAssertEqual(try Data(contentsOf: store.file), legacyData)
        try store.save(migrated)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: store.file)).version, 2)

        migrated.version = 1
        migrated.rules[0].match.path = .init(type: .exact, path: "/work")
        try JSONEncoder().encode(migrated).write(to: store.file)
        XCTAssertThrowsError(try store.load())
    }

    private func webLink(_ address: String) throws -> WebLink {
        try XCTUnwrap(URL(string: address).flatMap(WebLink.init))
    }
}
