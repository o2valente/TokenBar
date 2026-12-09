import AppKit
import SwiftUI
import XCTest
@testable import TokenBarLib

@MainActor
final class PopoverInteractionTests: XCTestCase {
    func testDisclosureSurvivesRefreshAndRepeatedClicks() {
        _ = NSApplication.shared
        let defaults = UserDefaults(suiteName: "test.popover.\(UUID().uuidString)")!
        let manager = ProviderManager(defaults: defaults)
        manager.instanceConfigs = [
            ProviderInstanceConfig(id: "codex", typeId: "codex", label: "Codex",
                                   enabled: true, isAutoDetected: true),
            ProviderInstanceConfig(id: "gemini", typeId: "gemini", label: "Gemini",
                                   enabled: true, isAutoDetected: true)
        ]
        func snapshot(_ percent: Double) -> UsageSnapshot {
            UsageSnapshot(providerId: "codex", quotas: [
                UsageQuota(percentUsed: percent, label: "Weekly"),
                UsageQuota(percentUsed: 20, label: "5 hours")
            ], capturedAt: Date(), accountTier: nil)
        }
        manager.snapshots["codex"] = snapshot(50)
        manager.snapshots["gemini"] = UsageSnapshot(providerId: "gemini", quotas: [
            UsageQuota(percentUsed: 40, label: "Weekly")
        ], capturedAt: Date(), accountTier: nil)

        let controller = NSHostingController(rootView: TokenBarPopoverView(
            manager: manager, refresh: {}, openSettings: {}, quit: {}
        ))
        controller.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: controller)
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.35)) }
        func clickDisclosure() {
            let view = controller.view
            // Center of the first provider's 28pt disclosure button.
            let point = view.convert(NSPoint(x: 238, y: view.isFlipped ? 30 : view.bounds.height - 30), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1
                )!
                window.sendEvent(event)
            }
        }
        settle()
        let collapsed = controller.preferredContentSize.height
        XCTAssertGreaterThan(controller.preferredContentSize.width, 500)
        XCTAssertGreaterThan(collapsed, 150)
        clickDisclosure()
        settle()
        let expanded = controller.preferredContentSize.height
        XCTAssertGreaterThan(expanded, collapsed + 40)

        manager.snapshots["codex"] = snapshot(51)
        settle()
        XCTAssertEqual(controller.preferredContentSize.height, expanded, accuracy: 1)

        for _ in 0..<4 {
            clickDisclosure()
            settle()
            XCTAssertEqual(controller.preferredContentSize.height, collapsed, accuracy: 1)
            clickDisclosure()
            settle()
            XCTAssertEqual(controller.preferredContentSize.height, expanded, accuracy: 1)
        }
    }
}
