import AppKit
import Testing
@testable import ApplesDynamicIsland

@MainActor
struct FloatingPanelTests {
    @Test func configuresNonActivatingFloatingPanelAcrossAllSpacesAndFullscreen() {
        let panel = FloatingChatPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600))

        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.styleMask.contains(.titled))
        #expect(panel.styleMask.contains(.resizable))
        #expect(panel.styleMask.contains(.closable))
        #expect(panel.styleMask.contains(.miniaturizable))
        #expect(panel.standardWindowButton(.miniaturizeButton)?.isEnabled == true)
        #expect(panel.isFloatingPanel)
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.sharingType == .none)
        #expect(!panel.hidesOnDeactivate)
        #expect(panel.canBecomeKey)
        #expect(panel.minSize == NSSize(width: 340, height: 420))
    }
}
