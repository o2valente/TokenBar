import XCTest
@testable import TokenBarLib

final class RecentProviderTests: XCTestCase {
    private func manager() -> ProviderManager {
        let suiteName = "test.recent.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let manager = ProviderManager(defaults: defaults)
        manager.instanceConfigs = [
            ProviderInstanceConfig(id: "codex", typeId: "codex", label: "Codex",
                                   enabled: true, isAutoDetected: true),
            ProviderInstanceConfig(id: "gemini", typeId: "gemini", label: "Gemini",
                                   enabled: true, isAutoDetected: true)
        ]
        return manager
    }

    private func snapshot(_ id: String, _ percent: Double, at time: TimeInterval,
                          secondary: Double = 10) -> UsageSnapshot {
        UsageSnapshot(providerId: id, quotas: [
            UsageQuota(percentUsed: percent, label: "Weekly"),
            UsageQuota(percentUsed: secondary, label: "5 hours")
        ], capturedAt: Date(timeIntervalSince1970: time), accountTier: nil)
    }

    func testInitialFetchAndUnchangedRefreshDoNotSelectLastResponse() {
        let manager = manager()
        XCTAssertFalse(manager.showNameInMenuBar)
        XCTAssertTrue(manager.showIconInMenuBar)
        manager.recordSnapshot(snapshot("codex", 50, at: 1))
        manager.recordSnapshot(snapshot("gemini", 40, at: 2))
        manager.recordSnapshot(snapshot("gemini", 40, at: 3))
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["codex"])
    }

    func testSwitchesForChangesInEitherUsageWindow() {
        let manager = manager()
        manager.recordSnapshot(snapshot("codex", 50, at: 1))
        manager.recordSnapshot(snapshot("gemini", 40, at: 2))
        manager.recordSnapshot(snapshot("gemini", 40.1, at: 3))
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["gemini"])
        manager.recordSnapshot(snapshot("codex", 50, at: 4, secondary: 11))
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["codex"])
        manager.recordSnapshot(snapshot("gemini", 40.1, at: 5))
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["codex"])
    }

    func testIgnoresMetadataQuotaOrderAndNewQuota() {
        let manager = manager()
        manager.recordSnapshot(snapshot("codex", 50, at: 1))
        manager.recordSnapshot(snapshot("gemini", 40, at: 2))
        manager.recordSnapshot(snapshot("gemini", 41, at: 3))
        manager.recordSnapshot(UsageSnapshot(providerId: "codex", quotas: [
            UsageQuota(percentUsed: 10, label: "5 hours", resetsAt: Date()),
            UsageQuota(percentUsed: 50, label: "Weekly", detailText: "updated"),
            UsageQuota(percentUsed: 5, label: "New window")
        ], capturedAt: Date(timeIntervalSince1970: 4), accountTier: "Pro"))
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["gemini"])
    }

    func testRetainsSelectionAndBaselineAcrossRelaunch() {
        let manager = manager()
        manager.recordSnapshot(snapshot("codex", 50, at: 1))
        manager.recordSnapshot(snapshot("gemini", 40, at: 2))
        manager.recordSnapshot(snapshot("gemini", 41, at: 3))
        manager.saveConfigs()
        let relaunched = ProviderManager(defaults: manager.defaults)
        XCTAssertEqual(relaunched.menuBarConfigs.map(\.id), ["gemini"])
        relaunched.recordSnapshot(snapshot("codex", 50, at: 4))
        XCTAssertEqual(relaunched.menuBarConfigs.map(\.id), ["gemini"])
        relaunched.recordSnapshot(snapshot("codex", 51, at: 5))
        XCTAssertEqual(relaunched.menuBarConfigs.map(\.id), ["codex"])
    }

    func testDisabledAndRemovedProvidersCannotStaySelected() {
        let manager = manager()
        manager.recordSnapshot(snapshot("gemini", 40, at: 1))
        manager.recordSnapshot(snapshot("gemini", 41, at: 2))
        manager.instanceConfigs[1].enabled = false
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["codex"])
        manager.instanceConfigs[1].enabled = true
        manager.removeInstance("gemini")
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["codex"])
        manager.instanceConfigs[0].enabled = false
        XCTAssertTrue(manager.menuBarConfigs.isEmpty)
    }

    func testStaleResponseCannotOverrideLatestActivityOrSnapshot() {
        let manager = manager()
        manager.recordSnapshot(snapshot("codex", 50, at: 1))
        manager.recordSnapshot(snapshot("gemini", 40, at: 2))
        manager.recordSnapshot(snapshot("codex", 51, at: 10))
        manager.recordSnapshot(snapshot("gemini", 41, at: 12))
        manager.recordSnapshot(snapshot("codex", 55, at: 8))
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["gemini"])
        XCTAssertEqual(manager.snapshots["codex"]?.quotas.first?.percentUsed, 51)
    }

    func testCanOptBackIntoShowingAllProviders() {
        let manager = manager()
        manager.showOnlyRecentProvider = false
        manager.saveMenuBarSettings()
        XCTAssertEqual(manager.menuBarConfigs.map(\.id), ["codex", "gemini"])
        XCTAssertFalse(ProviderManager(defaults: manager.defaults).showOnlyRecentProvider)
    }
}
