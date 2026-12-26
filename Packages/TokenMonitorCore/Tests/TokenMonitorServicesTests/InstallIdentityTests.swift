import Foundation
import Testing
@testable import TokenMonitorServices

@Suite("InstallIdentity")
struct InstallIdentityTests {
    private func fresh() -> (UserDefaults, String) {
        let name = "install-id-tests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func sendsByDefaultAndCreatesALowercaseIDOnce() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        let fixed = UUID(uuidString: "ABCDEF01-2345-6789-ABCD-EF0123456789")!
        let identity = InstallIdentity(defaults: defaults, makeID: { fixed })
        #expect(identity.sends)
        #expect(defaults.string(forKey: InstallIdentity.idKey) == nil)       // lazy: nothing until a check needs it
        #expect(identity.idForCheck() == "abcdef01-2345-6789-abcd-ef0123456789")
        #expect(InstallIdentity(defaults: defaults, makeID: { UUID() }).idForCheck() == "abcdef01-2345-6789-abcd-ef0123456789")
    }

    @Test func offSendsNothingAndDeletesTheID() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        let identity = InstallIdentity(defaults: defaults)
        _ = identity.idForCheck()
        #expect(defaults.string(forKey: InstallIdentity.idKey) != nil)
        identity.setSends(false)
        #expect(!identity.sends)
        #expect(defaults.string(forKey: InstallIdentity.idKey) == nil)
        #expect(identity.idForCheck() == nil)
        #expect(identity.feedParameters().isEmpty)
        #expect(defaults.string(forKey: InstallIdentity.idKey) == nil)       // still nothing made while off
    }

    @Test func turningItBackOnMakesANewID() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        var ids = [UUID(), UUID()].makeIterator()
        let identity = InstallIdentity(defaults: defaults, makeID: { ids.next()! })
        let first = identity.idForCheck()
        identity.setSends(false)
        identity.setSends(true)
        let second = identity.idForCheck()
        #expect(first != nil && second != nil && first != second)
    }

    @Test func feedParametersCarryOnlyTheID() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        let identity = InstallIdentity(defaults: defaults)
        let params = identity.feedParameters()
        #expect(params.count == 1)
        #expect(Set(params[0].keys) == ["key", "value"])
        #expect(params[0]["key"] == "id")
        #expect(params[0]["value"] == identity.idForCheck())
    }

    @Test func aDamagedStoredIDIsReplaced() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("not-an-id", forKey: InstallIdentity.idKey)
        let id = InstallIdentity(defaults: defaults).idForCheck()
        #expect(id != "not-an-id")
        #expect(id.map(InstallIdentity.isValid) == true)
    }
}
