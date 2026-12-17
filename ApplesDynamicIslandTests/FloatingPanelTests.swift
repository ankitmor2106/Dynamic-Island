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

struct NotchTargetTests {
    @Test func acceptsNotchAndSmallMarginButNotTheRestOfTheMenuBar() throws {
        let target = try #require(NotchTarget(
            left: CGRect(x: 0, y: 924, width: 645.5, height: 32),
            right: CGRect(x: 824.5, y: 924, width: 645.5, height: 32)
        ))
        #expect(target.contains(CGPoint(x: 735, y: 956)))
        #expect(target.contains(CGPoint(x: 735, y: 920)))
        #expect(!target.contains(CGPoint(x: 735, y: 900)))
        #expect(!target.contains(CGPoint(x: 640, y: 940)))
        #expect(!target.contains(CGPoint(x: 825, y: 940)))
    }

    @Test func ignoresFlatDisplaysAndHandlesOffsetScreens() throws {
        #expect(NotchTarget(left: nil, right: nil) == nil)
        let target = try #require(NotchTarget(
            left: CGRect(x: -1400, y: 80, width: 600, height: 30),
            right: CGRect(x: -600, y: 80, width: 600, height: 30)
        ))
        #expect(target.contains(CGPoint(x: -700, y: 100)))
        #expect(!target.contains(CGPoint(x: 700, y: 100)))
    }
}

extension NotchTargetTests {
    @Test func opensOnlyAfterThreeNearbyClicksBelowTheNotch() throws {
        let target = try #require(NotchTarget(
            left: CGRect(x: 0, y: 924, width: 645.5, height: 32),
            right: CGRect(x: 824.5, y: 924, width: 645.5, height: 32)
        ))
        var clicks = NotchClicks()
        func click(_ time: Double, x: CGFloat = 735, y: CGFloat = 900, drag: CGFloat = 0) -> Bool {
            _ = clicks.handle(down: true, point: CGPoint(x: x, y: y), time: time,
                              interval: 0.5, zones: [target.clickZone])
            return clicks.handle(down: false, point: CGPoint(x: x + drag, y: y), time: time + 0.03,
                                 interval: 0.5, zones: [target.clickZone])
        }
        #expect(!click(0))
        #expect(!click(0.2))
        #expect(!click(0.4, y: 940))
        #expect(!click(0.6))
        #expect(!click(0.8))
        #expect(!click(1.5))
        #expect(!click(1.7, x: 680))
        #expect(!click(1.9, x: 680, drag: 20))
        #expect(!click(2))
        #expect(!click(2.2))
        #expect(click(2.4, x: 738))
        #expect(!click(2.6))
    }
}

extension FloatingPanelTests {
    @Test func restoresCompactSizeAfterZoomOrResize() {
        let display = NSRect(x: 0, y: 40, width: 1470, height: 883)
        let compact = AppWindowManager.compactFrame(around: display, within: display)
        #expect(compact.size == NSSize(width: 400, height: 360))
        #expect(abs(compact.midX - display.midX) <= 0.5)
        #expect(abs(compact.midY - display.midY) <= 0.5)
        #expect(AppWindowManager.compactFrame(around: compact, within: display) == compact)
    }

    @Test func keepsCompactWindowOnVisibleScreen() {
        let display = NSRect(x: -1440, y: 50, width: 1440, height: 850)
        let previous = NSRect(x: -300, y: 650, width: 340, height: 320)
        let compact = AppWindowManager.compactFrame(around: previous, within: display)
        #expect(display.contains(compact))
        #expect(compact.maxY == display.maxY)
        #expect(compact.maxX == display.maxX)
    }
}

extension FloatingPanelTests {
    @Test func limitsEachDimensionToFortyFourPercentOfFullDisplay() {
        let limit = AppWindowManager.chatSizeLimit(for: NSSize(width: 1470, height: 956))
        #expect(limit == NSSize(width: 646, height: 420))
        let larger = AppWindowManager.chatSizeLimit(for: NSSize(width: 1920, height: 1080))
        #expect(larger == NSSize(width: 844, height: 475))
    }

    @Test func reducesOpeningSizeWhenDisplayIsSmall() {
        let screen = NSRect(x: -800, y: 0, width: 800, height: 600)
        let limit = AppWindowManager.chatSizeLimit(for: screen.size)
        let frame = AppWindowManager.compactFrame(around: screen, within: screen, limit: limit)
        #expect(frame.size == NSSize(width: 352, height: 264))
        #expect(screen.contains(frame))
    }
}

extension FloatingPanelTests {
    @Test func distinguishesLoginFromManualLaunch() {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                           eventID: AEEventID(kAEOpenApplication),
                                           targetDescriptor: nil, returnID: -1, transactionID: 0)
        #expect(!AppDelegate.isLoginLaunch(nil))
        #expect(!AppDelegate.isLoginLaunch(event))
        event.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
                       forKeyword: AEKeyword(keyAEPropData))
        #expect(AppDelegate.isLoginLaunch(event))
    }
}
