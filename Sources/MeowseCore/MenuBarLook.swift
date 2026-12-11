import Foundation

/// What the menu bar icon draws: the mouse with cat ears, or the trackpad
/// with a paw on it, and what's added to them. Drawn by the app.
public struct MenuBarLook: Equatable, Sendable {
    public enum Eyes: Sendable { case none, closed, half, open }

    /// Open while Keep Awake is on; closed and half open only while blinking.
    public var eyes = Eyes.none
    /// Motion lines beside the mouse while Wiggle Cursor is on.
    public var wiggling = false
    /// A dot while an update is waiting.
    public var update = false
    /// The mouse's wheel, while scrolling is handled.
    public var wheel = true
    /// How far the eyes sit above their place under the wheel, in the
    /// outline's 24-unit grid.
    public var eyeLift = 0.0
    public static let liftedEyes = 1.7
    /// 0 is the mouse and 1 the trackpad; between them, frames of the change.
    public var pad = 0.0
    /// On the trackpad, 0 shows the paw and 1 the face; between them, the
    /// two scroll past each other.
    public var face = 0.0

    public init(eyes: Eyes = .none, wiggling: Bool = false, update: Bool = false, wheel: Bool = true,
                eyeLift: Double = 0, pad: Double = 0, face: Double = 0) {
        self.eyes = eyes
        self.wiggling = wiggling
        self.update = update
        self.wheel = wheel
        self.eyeLift = eyeLift
        self.pad = pad
        self.face = face
    }

    /// The look for what Meowse is doing.
    public init(_ activity: MenuBarStatus, awake: Bool, wiggling: Bool, update: Bool) {
        self.init(eyes: awake ? .open : .none, update: update, wheel: activity.wheel)
        // Without the wheel above them, the eyes sit higher in the face. They
        // keep that height while they blink shut, too.
        if !activity.wheel { eyeLift = Self.liftedEyes }
        if activity.trackpad {
            // Keep Awake shows the cat's face on the trackpad instead of the
            // paw. The trackpad has no motion lines, so Wiggle Cursor doesn't
            // change how it looks.
            pad = 1
            face = awake ? 1 : 0
        } else {
            self.wiggling = wiggling
        }
    }
}

/// How the icon changes from one look to the next: at once, or as frames
/// shown one after another.
public struct MenuBarTransition: Equatable, Sendable {
    public struct Frame: Equatable, Sendable {
        public var look: MenuBarLook
        /// Seconds after the change starts.
        public var delay: Double
    }

    /// The last is always the look changed to.
    public let frames: [Frame]
    /// Whether a change made at once cross-fades.
    public let fade: Bool

    /// - Parameters:
    ///   - shown: what the icon shows now; nil while it's hidden.
    ///   - eyesWereOpen: whether the eyes were last meant to be open. What's
    ///     shown may be partway through a blink.
    ///   - animate: false with Reduce Motion.
    public init(from shown: MenuBarLook?, to look: MenuBarLook, eyesWereOpen: Bool, animate: Bool) {
        guard animate, let shown else {
            self.init(frames: [Frame(look: look, delay: 0)], fade: false)
            return
        }
        let eyesOpen = look.eyes == .open
        if shown.pad != look.pad {
            // Mouse and trackpad turn into each other over eight frames. The
            // mouse keeps its wheel and eyes while they draw in or out, and
            // the trackpad its paw or face while it stamps down or lifts.
            let toPad = look.pad > shown.pad
            let mouse = toPad ? shown : look
            let pad = toPad ? look : shown
            self.init(steps: 8, every: 0.035, to: look) { t in
                var frame = look
                frame.pad = shown.pad + (look.pad - shown.pad) * t
                frame.wheel = mouse.wheel
                frame.eyes = mouse.eyes
                frame.eyeLift = mouse.eyeLift
                frame.face = pad.face
                return frame
            }
        } else if look.pad == 1 && shown.face != look.face {
            // On the trackpad, the paw and face scroll past each other over five.
            self.init(steps: 5, every: 0.035, to: look) { t in
                var frame = look
                frame.face = shown.face + (look.face - shown.face) * t
                return frame
            }
        } else if eyesOpen == eyesWereOpen, eyesOpen, shown.eyes == .open, shown.eyeLift != look.eyeLift {
            // The eyes slide to their new height over four frames.
            self.init(steps: 4, every: 0.035, to: look) { t in
                var frame = look
                frame.eyeLift = shown.eyeLift + (look.eyeLift - shown.eyeLift) * t * t * (3 - 2 * t)
                return frame
            }
        } else if eyesOpen != eyesWereOpen {
            // Opening, the eyes pass through closed and half open; closing, the reverse.
            let steps: [MenuBarLook.Eyes] = eyesOpen ? [.closed, .half, .open] : [.half, .closed, .none]
            self.init(frames: steps.enumerated().map { i, eyes in
                var frame = look
                frame.eyes = eyes
                return Frame(look: frame, delay: 0.07 * Double(i))
            }, fade: false)
        } else {
            self.init(frames: [Frame(look: look, delay: 0)], fade: true)
        }
    }

    private init(frames: [Frame], fade: Bool) {
        self.frames = frames
        self.fade = fade
    }

    /// `count` frames `every` seconds apart, made for t from 1/count to 1;
    /// the last is exactly `look`.
    private init(steps count: Int, every interval: Double, to look: MenuBarLook, frame: (Double) -> MenuBarLook) {
        self.init(frames: (1...count).map { i in
            Frame(look: i == count ? look : frame(Double(i) / Double(count)), delay: interval * Double(i - 1))
        }, fade: false)
    }
}
