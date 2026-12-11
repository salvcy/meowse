import XCTest
@testable import MeowseCore

final class MenuBarLookTests: XCTestCase {
    private func activity(device: ScrollDevice? = nil, touch: TouchKind? = nil, enabled: Bool = true) -> MenuBarStatus {
        var s = Settings()
        s.enabled = enabled
        return MenuBarStatus(configuration: EngineConfig(s),
                             pause: ScrollingPause(trusted: true, enabled: enabled, engine: .active, device: device, touch: touch),
                             trusted: true, engine: .active, pointerActive: false, awake: false, wiggling: false)
    }

    private let mouse = MenuBarLook()
    private let awakeMouse = MenuBarLook(eyes: .open)
    private let pad = MenuBarLook(wheel: false, eyeLift: MenuBarLook.liftedEyes, pad: 1)
    private let face = MenuBarLook(eyes: .open, wheel: false, eyeLift: MenuBarLook.liftedEyes, pad: 1, face: 1)

    private func change(_ from: MenuBarLook?, _ to: MenuBarLook, eyesWereOpen: Bool? = nil,
                        animate: Bool = true) -> MenuBarTransition {
        MenuBarTransition(from: from, to: to, eyesWereOpen: eyesWereOpen ?? (from?.eyes == .open), animate: animate)
    }

    private func frames(_ from: MenuBarLook?, _ to: MenuBarLook) -> [MenuBarLook] {
        change(from, to).frames.map(\.look)
    }

    func testTheLookFollowsWhatMeowseDoes() {
        XCTAssertEqual(MenuBarLook(activity(), awake: false, wiggling: false, update: false), mouse)
        XCTAssertEqual(MenuBarLook(activity(), awake: true, wiggling: true, update: true),
                       MenuBarLook(eyes: .open, wiggling: true, update: true))
        let trackpad = activity(device: .touch, touch: .trackpad)
        XCTAssertEqual(MenuBarLook(trackpad, awake: false, wiggling: false, update: false), pad)
        XCTAssertEqual(MenuBarLook(trackpad, awake: true, wiggling: false, update: false), face)
        // The trackpad has no motion lines, so Wiggle Cursor leaves it as it is.
        XCTAssertEqual(MenuBarLook(trackpad, awake: false, wiggling: true, update: false), pad)
        // A Magic Mouse, or paused scrolling, is the mouse without its wheel.
        XCTAssertEqual(MenuBarLook(activity(device: .touch, touch: .magicMouse), awake: true, wiggling: true, update: false),
                       MenuBarLook(eyes: .open, wiggling: true, wheel: false, eyeLift: MenuBarLook.liftedEyes))
        XCTAssertEqual(MenuBarLook(activity(device: .touch, touch: .trackpad, enabled: false), awake: false, wiggling: false, update: false),
                       MenuBarLook(wheel: false, eyeLift: MenuBarLook.liftedEyes))
    }

    func testNothingAnimatesWhenTheIconAppearsOrWithReduceMotion() {
        for transition in [change(nil, pad), change(mouse, pad, animate: false), change(mouse, awakeMouse, animate: false)] {
            XCTAssertEqual(transition.frames.count, 1)
            XCTAssertEqual(transition.frames.first?.delay, 0)
            XCTAssertFalse(transition.fade)
        }
    }

    func testEveryChangeEndsOnExactlyItsLook() {
        // Including from frames partway through a change, or a blink.
        let looks = [mouse, awakeMouse, pad, face,
                     MenuBarLook(wheel: false, eyeLift: MenuBarLook.liftedEyes),
                     MenuBarLook(eyes: .open, update: true),
                     MenuBarLook(eyes: .half, pad: 0.375, face: 1),
                     MenuBarLook(eyes: .open, wheel: false, eyeLift: MenuBarLook.liftedEyes, pad: 1, face: 0.6)]
        for from in looks {
            for to in looks where to.eyes != .half {
                for eyesWereOpen in [false, true] {
                    let frames = change(from, to, eyesWereOpen: eyesWereOpen).frames
                    XCTAssertEqual(frames.last?.look, to)
                    XCTAssertEqual(frames.first?.delay, 0)
                    XCTAssertEqual(frames.map(\.delay), frames.map(\.delay).sorted())
                }
            }
        }
    }

    func testTheMouseKeepsItsWheelAndEyesWhileTurningIntoTheTrackpad() {
        let frames = frames(awakeMouse, face)
        XCTAssertEqual(frames.map(\.pad), (1...8).map { Double($0) / 8 })
        for frame in frames.dropLast() {
            XCTAssertTrue(frame.wheel)
            XCTAssertEqual(frame.eyes, .open)
            XCTAssertEqual(frame.eyeLift, 0)
            // It's the face that stamps down, not the paw.
            XCTAssertEqual(frame.face, 1)
        }
        XCTAssertTrue(self.frames(mouse, pad).dropLast().allSatisfy { $0.wheel && $0.face == 0 })
    }

    func testTheTrackpadKeepsItsFaceWhileTurningBack() {
        let frames = frames(face, awakeMouse)
        XCTAssertEqual(frames.map(\.pad), (0..<8).reversed().map { Double($0) / 8 })
        for frame in frames.dropLast() {
            XCTAssertEqual(frame.face, 1)
            // The mouse's wheel and eyes draw in as it comes back.
            XCTAssertTrue(frame.wheel)
            XCTAssertEqual(frame.eyes, .open)
            XCTAssertEqual(frame.eyeLift, 0)
        }
    }

    func testAChangeCutShortGoesOnFromWhereItIs() {
        let halfway = frames(mouse, pad)[3]
        XCTAssertEqual(halfway.pad, 0.5)
        let back = frames(halfway, mouse)
        XCTAssertEqual(back.map(\.pad), [0.4375, 0.375, 0.3125, 0.25, 0.1875, 0.125, 0.0625, 0])
        XCTAssertTrue(back.allSatisfy(\.wheel))
    }

    func testPawAndFaceScrollPastEachOtherOnTheTrackpad() {
        let on = change(pad, face, eyesWereOpen: false)
        XCTAssertEqual(on.frames.map(\.look.face), [0.2, 0.4, 0.6, 0.8, 1])
        XCTAssertTrue(on.frames.allSatisfy { $0.look.pad == 1 })
        for (i, frame) in on.frames.enumerated() { XCTAssertEqual(frame.delay, 0.035 * Double(i), accuracy: 1e-9) }
        let off = change(face, pad, eyesWereOpen: true).frames.map(\.look.face)
        for (face, expected) in zip(off, [0.8, 0.6, 0.4, 0.2, 0]) { XCTAssertEqual(face, expected, accuracy: 1e-9) }
    }

    func testTheEyesBlinkOpenAndShutOnTheMouse() {
        let open = change(mouse, awakeMouse, eyesWereOpen: false)
        XCTAssertEqual(open.frames.map(\.look.eyes), [.closed, .half, .open])
        XCTAssertEqual(open.frames.map(\.delay), [0, 0.07, 0.14])
        XCTAssertEqual(change(awakeMouse, mouse, eyesWereOpen: true).frames.map(\.look.eyes), [.half, .closed, .none])
    }

    func testTheEyesSlideToTheirNewHeight() {
        let lifted = MenuBarLook(eyes: .open, wheel: false, eyeLift: MenuBarLook.liftedEyes)
        let slide = frames(awakeMouse, lifted)
        XCTAssertEqual(slide.count, 4)
        XCTAssertEqual(slide.map(\.eyeLift), slide.map(\.eyeLift).sorted())
        XCTAssertTrue(slide.allSatisfy { $0.eyes == .open && !$0.wheel })
    }

    func testOtherChangesCrossFade() {
        let dot = change(pad, MenuBarLook(update: true, wheel: false, eyeLift: MenuBarLook.liftedEyes, pad: 1))
        XCTAssertEqual(dot.frames.count, 1)
        XCTAssertTrue(dot.fade)
    }
}
