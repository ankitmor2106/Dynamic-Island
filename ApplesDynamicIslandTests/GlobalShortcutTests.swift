import Foundation
import Testing
@testable import ApplesDynamicIsland

struct GlobalShortcutTests {
    @Test func detectsF6And6ChordInEitherOrderAndPreventsRepeatDoubleFire() {
        var detector = FnF66ChordDetector(chordWindow: 0.70, triggerCooldown: 0.40)
        let t0 = Date(timeIntervalSince1970: 1000)

        // F6 then 6 while F6 held
        let r1 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCodeF6, hasDisallowedModifiers: false, isRepeat: false), now: t0)
        #expect(!r1)
        let r2 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCode6, hasDisallowedModifiers: false, isRepeat: false), now: t0.addingTimeInterval(0.08))
        #expect(r2)

        // Key repeat must not double-toggle
        let rRepeat = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCode6, hasDisallowedModifiers: false, isRepeat: true), now: t0.addingTimeInterval(0.12))
        #expect(!rRepeat)

        // External Carbon trigger within cooldown is deduplicated
        let rExt = detector.recordExternalTrigger(now: t0.addingTimeInterval(0.20))
        #expect(!rExt)

        _ = detector.process(.keyUp(keyCode: FnF66ChordDetector.keyCode6), now: t0.addingTimeInterval(0.15))
        _ = detector.process(.keyUp(keyCode: FnF66ChordDetector.keyCodeF6), now: t0.addingTimeInterval(0.15))

        // Reverse order (6 then F6) after cooldown
        let t1 = t0.addingTimeInterval(1.0)
        let r3 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCodeKeypad6, hasDisallowedModifiers: false, isRepeat: false), now: t1)
        #expect(!r3)
        let r4 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCodeF6, hasDisallowedModifiers: false, isRepeat: false), now: t1.addingTimeInterval(0.10))
        #expect(r4)
    }

    @Test func detectsSequentialChordWithinWindowAndIgnoresDisallowedModifiers() {
        var detector = FnF66ChordDetector(chordWindow: 0.70, triggerCooldown: 0.40)
        let t0 = Date(timeIntervalSince1970: 2000)

        // Tap F6 then tap 6 within 300ms
        let r1 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCodeF6, hasDisallowedModifiers: false, isRepeat: false), now: t0)
        #expect(!r1)
        _ = detector.process(.keyUp(keyCode: FnF66ChordDetector.keyCodeF6), now: t0.addingTimeInterval(0.05))
        let r2 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCode6, hasDisallowedModifiers: false, isRepeat: false), now: t0.addingTimeInterval(0.30))
        #expect(r2)

        // Tap and release F6, then press 6 outside chord window -> does not trigger
        let t1 = t0.addingTimeInterval(1.0)
        let r3 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCodeF6, hasDisallowedModifiers: false, isRepeat: false), now: t1)
        #expect(!r3)
        _ = detector.process(.keyUp(keyCode: FnF66ChordDetector.keyCodeF6), now: t1.addingTimeInterval(0.05))
        let r4 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCode6, hasDisallowedModifiers: false, isRepeat: false), now: t1.addingTimeInterval(1.0))
        #expect(!r4)

        // Disallowed modifiers (e.g. Command+F6+6) are ignored
        let t2 = t0.addingTimeInterval(3.0)
        let r5 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCodeF6, hasDisallowedModifiers: true, isRepeat: false), now: t2)
        #expect(!r5)
        let r6 = detector.process(.keyDown(keyCode: FnF66ChordDetector.keyCode6, hasDisallowedModifiers: true, isRepeat: false), now: t2.addingTimeInterval(0.05))
        #expect(!r6)
    }
}

extension GlobalShortcutTests {
    @Test func carbonF6CombinesWithMonitoredDigitEvenAfterLongHold() {
        var detector = FnF66ChordDetector()
        let start = Date()
        let six = FnF66ChordDetector.EventKind.keyDown(
            keyCode: FnF66ChordDetector.keyCode6, hasDisallowedModifiers: false, isRepeat: false
        )
        let pressed = detector.processF6HotKey(pressed: true, now: start)
        let held = detector.process(six, now: start.addingTimeInterval(1))
        let duplicate = detector.recordExternalTrigger(now: start.addingTimeInterval(1.01))
        #expect(!pressed)
        #expect(held)
        #expect(!duplicate)

        let nextPress = detector.processF6HotKey(pressed: true, now: start.addingTimeInterval(2))
        let released = detector.processF6HotKey(pressed: false, now: start.addingTimeInterval(2.1))
        let lateDigit = detector.process(six, now: start.addingTimeInterval(3))
        #expect(!nextPress)
        #expect(!released)
        #expect(!lateDigit)
    }
}
