import Foundation
import Testing

@testable import CartridgeKit

struct AutomaticChecksTests {
    private func isolated(_ body: (UserDefaults, AutomaticChecks) throws -> Void) throws {
        let suite = "TeleOS.Tests.AutomaticChecks." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults, AutomaticChecks(defaults: defaults))
    }

    @Test func freshInstall() throws {
        try isolated { defaults, settings in
            #expect(settings.console)
            #expect(!settings.consoleChosen)
            #expect(!settings.packages)
            #expect(!settings.shops)
            #expect(settings.shouldAsk(version: "3.0.4"))
            #expect(defaults.object(forKey: "checkGitHub") == nil)
            let scheduled = settings.due(now: Date(), lastConsole: nil, lastPackages: nil)
            #expect(scheduled.includes(.system))
            #expect(!scheduled.includes(.controller))
            #expect(!scheduled.includes(.game))
            let official = try GitHubSource("https://github.com/someone-in-texas/TeleOS-for-Mac")
            let fork = try GitHubSource("https://github.com/example/local")
            #expect(settings.allowsConsole(source: official, branch: "main"))
            #expect(!settings.allowsConsole(source: official, branch: "personal"))
            #expect(!settings.allowsConsole(source: fork, branch: "main"))
            settings.setConsole(false)
            #expect(!settings.allowsConsole(source: official, branch: "main"))
            #expect(settings.shouldAsk(version: "3.0.4"))
        }
    }

    @Test func notNowRequiresANewerVersion() throws {
        try isolated { defaults, first in
            first.deferPackages(version: "3.0.4")
            let next = AutomaticChecks(defaults: defaults)
            #expect(!next.packages)
            #expect(!next.shouldAsk(version: "3.0.4"))
            #expect(!next.shouldAsk(version: "3.0.4+32"))
            #expect(!next.shouldAsk(version: "3.0.3"))
            #expect(!next.shouldAsk(version: "Development"))
            #expect(next.shouldAsk(version: "3.0.10"))
            next.deferPackages(version: "3.0.10")
            next.deferPackages(version: "3.0.4")
            #expect(!first.shouldAsk(version: "3.0.10"))
        }
    }

    @Test func permanentAnswersAndManualOverrides() throws {
        try isolated { defaults, first in
            first.deferPackages(version: "3.0.4")
            first.setPackages(false)
            let next = AutomaticChecks(defaults: defaults)
            #expect(!next.packages)
            #expect(!next.shouldAsk(version: "4.0.0"))
            #expect(next.console)
            next.setConsole(false)
            next.setPackages(true)
            #expect(first.packages)
            #expect(!first.console)
            #expect(!first.shops)
            #expect(!first.shouldAsk(version: "4.0.0"))
            #expect(defaults.object(forKey: "useGitHubCLI") == nil)
            #expect(defaults.object(forKey: "checkGitHub") == nil)
            next.setPackages(false)
            next.setShops(true)
            #expect(first.shops)
            #expect(!first.packages)
            #expect(!first.shouldAsk(version: "4.0.0"))
        }
    }

    @Test(arguments: [true, false]) func legacyChoice(_ value: Bool) throws {
        try isolated { defaults, settings in
            defaults.set(value, forKey: "checkGitHub")
            #expect(settings.console == value)
            #expect(settings.packages == value)
            #expect(settings.shops == value)
            #expect(!settings.shouldAsk(version: "3.0.4"))
            settings.setConsole(!value)
            #expect(settings.packages == value)
            settings.setPackages(!value)
            #expect(settings.shops == value)
            #expect(defaults.bool(forKey: "checkGitHub") == value)
        }
    }

    @Test func schedulesAreIndependent() throws {
        try isolated { _, settings in
            let now = Date(timeIntervalSinceReferenceDate: 100_000)
            let yesterday = now.addingTimeInterval(-86_400)
            let recent = yesterday.addingTimeInterval(1)
            settings.setPackages(true)
            #expect(settings.due(now: now, lastConsole: yesterday, lastPackages: nil) == .all)
            #expect(settings.due(now: now, lastConsole: yesterday, lastPackages: recent) == .console)
            let packages = settings.due(now: now, lastConsole: recent, lastPackages: yesterday)
            #expect(packages.includes(.game) && packages.includes(.controller))
            #expect(!packages.includes(.system))
            #expect(settings.due(now: now, lastConsole: now, lastPackages: recent).isEmpty)
            settings.setPackages(false)
            settings.setConsole(false)
            #expect(settings.due(now: now, lastConsole: nil, lastPackages: nil).isEmpty)
        }
    }
}
