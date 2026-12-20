import Foundation
import Testing

@testable import CartridgeKit

struct PackageVersionTests {
    @Test func equivalentVersionsShareOneReminderKey() throws {
        let versions = try ["1", "1.0", "1.0.0", "1+001", "1.0+build.7-a"].map(PackageVersion.init)
        #expect(Set(versions).count == 1)
        for version in versions {
            #expect(version.normalized == "1.0.0")
            #expect(!version.isPrerelease)
        }
        let candidate = try PackageVersion("1.9-rc.0+001")
        #expect(candidate.isPrerelease)
        #expect(candidate.normalized == "1.9.0-rc.0")
        #expect(try candidate == PackageVersion("1.9.0-rc.0+other"))
    }

    @Test func ordersNumbersAndPrereleasesByPrecedence() throws {
        let versions = try [
            "0", "0.0.1", "0.1", "1-0", "1-9", "1-10", "1-01alpha", "1-A", "1.0.0-alpha", "1-alpha.1",
            "1-alpha.beta", "1-beta", "1-beta.2", "1-beta.11", "1-rc.1", "1", "1.0.9", "1.0.10", "1.9",
            "1.10", "2", "10", "9999999999999999999999999999999", "10000000000000000000000000000000",
        ].map(PackageVersion.init)
        for (left, a) in versions.enumerated() {
            for (right, b) in versions.enumerated() {
                #expect((a < b) == (left < right))
                #expect((a == b) == (left == right))
            }
        }
        #expect(try PackageVersion("1-99999999999999999999") < PackageVersion("1-100000000000000000000"))
    }

    @Test func rejectsMalformedVersionsWithoutGuessing() {
        for bad in [
            "", ".", ".1", "1.", "1..2", "1.2.3.4", "1.00", "00", "01.0", "1.0.01", "1.2.3-", "1-.",
            "1-a.", "1-a..1", "1-.a", "1-01", "1-a.01", "1-α", "1-βeta", "1-rc_1", "1+", "1+a.",
            "1+a..b", "1+.", "1+a+b", "+1", "-1", "1.2x", "v1.0", "1.2.*", "1 2", " 1", "1\n", "１.２",
            "1.0+1\0", String(repeating: "1", count: 33),
        ] {
            #expect(throws: CartridgeError.self) { try PackageVersion(bad) }
        }
    }

    @Test func explicitPoliciesValidateRequiredFields() throws {
        for policy in UpdatePolicy.allCases {
            #expect(try UpdatePolicy(declaration: policy.rawValue) == policy)
            #expect(try JSONDecoder().decode(UpdatePolicy.self, from: JSONEncoder().encode(policy)) == policy)
            try policy.validate(version: "1.4.0")
        }
        for bad in ["", " ", "latest", "Version", " release", "releases", "commit\n"] {
            #expect(throws: CartridgeError.self) { try UpdatePolicy(declaration: bad) }
        }
        for bad in [nil, "", "Summer Edition", "1.2.3.4"] {
            try UpdatePolicy.commit.validate(version: bad)
            for policy in [UpdatePolicy.version, .release] {
                #expect(throws: CartridgeError.self) { try policy.validate(version: bad) }
            }
        }
    }
}
