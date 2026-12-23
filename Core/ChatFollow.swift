import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Decides where the chat scrolls while an answer grows – the only place that does. One position per display frame,
/// always towards the newest text, without overshooting; a finger on the screen or scrolling up pauses it.
public struct ChatFollow: Equatable, Sendable {
    public private(set) var isFollowing = true
    /// A finger moves the chat, or it still rolls from that.
    public private(set) var isTouched = false
    /// The first position of a chat that was just opened: set at once, not animated.
    public private(set) var isOpening = true
    /// An answer is being written.
    public var isLive = false

    /// The visible area became larger (keyboard closed): the gap below the text is closed completely.
    public private(set) var isSettling = false

    /// Further away than this, a user who scrolls up is reading.
    public static let pauseDistance: CGFloat = 32
    /// This close to the end, following continues.
    public static let resumeDistance: CGFloat = 24
    /// After a stutter the chat catches up with what was written meanwhile instead of staying behind.
    static let longestFrame = 0.1
    /// Markdown may shrink by a line while it streams ("| a |" becomes a table): the text stays where it is.
    public static let toleratedShrink: CGFloat = 64

    /// Lowest point the user's finger has reached in the current touch (scroll position).
    private var deepest: CGFloat?
    /// The finger moved the text back at least this far: the user wants to read older text.
    public static let intendedDistance: CGFloat = 12

    public init() {}

    /// The arrow back to the newest text.
    public func showsArrow(distance: CGFloat) -> Bool { !isFollowing && distance > Self.pauseDistance }

    public mutating func touchBegan(offset: CGFloat) { isTouched = true; isOpening = false; deepest = offset }

    /// The user moved the chat; `distance` = how far the end is below the visible area. Only the direction of the finger
    /// counts: an answer that grows by a few lines during a touch also increases the distance, and must not pause.
    public mutating func userScrolled(offset: CGFloat, distance: CGFloat) {
        isOpening = false
        let from = max(deepest ?? offset, offset)
        deepest = from
        if distance > Self.pauseDistance, from - offset > Self.intendedDistance { isFollowing = false }
    }

    /// The chat was moved away from the end without a finger (VoiceOver, status bar).
    public mutating func movedAway(distance: CGFloat) {
        isOpening = false
        if distance > Self.pauseDistance { isFollowing = false }
    }

    /// Finger lifted and the chat stands still.
    public mutating func touchEnded(distance: CGFloat) {
        isTouched = false
        deepest = nil
        if distance <= Self.resumeDistance { isFollowing = true }
    }

    /// The end came into view without a touch (VoiceOver, status bar, shorter content).
    public mutating func reachedEnd(distance: CGFloat) {
        if !isTouched, distance <= 1 { isFollowing = true }
    }

    /// The user opened or closed something in the chat: what is on the screen stays there.
    public mutating func hold() { isFollowing = false; isOpening = false; isSettling = false }

    /// After `hold`, once the layout is final: with the end still in view, following goes on.
    public mutating func released(distance: CGFloat) { if !isTouched, distance <= Self.resumeDistance { isFollowing = true } }

    /// New message sent, or arrow tapped.
    public mutating func jumpToEnd() { isFollowing = true; isTouched = false; isOpening = false; deepest = nil }

    /// The visible area changed (keyboard, input field, tab bar).
    public mutating func roomChanged() { isSettling = true }

    /// The end is at or below the bottom edge again.
    public mutating func settled() { isSettling = false }

    /// The opened chat has its final layout.
    public mutating func opened() { isOpening = false }

    /// The scroll position of the next frame, nil = stay. `end` = position that shows the newest text.
    public func next(offset: CGFloat, end: CGFloat, viewport: CGFloat, elapsed: Double, reduceMotion: Bool = false) -> CGFloat? {
        guard isFollowing, !isTouched else { return nil }
        let way = end - offset
        guard abs(way) > 0.4 else { return nil }
        if isOpening || reduceMotion { return end }
        if isLive, !isSettling, way < 0, -way <= Self.toleratedShrink { return nil }
        // Very far away: start one screen before the end instead of racing through the whole chat.
        let from = viewport > 0 && abs(way) > viewport * 2 ? end - (way > 0 ? viewport : -viewport) : offset
        let rest = end - from
        let step = rest * CGFloat(1 - exp(-15 * min(max(elapsed, 0.004), Self.longestFrame)))
        let moved = abs(step) < 0.5 ? (rest > 0 ? min(0.5, rest) : max(-0.5, rest)) : step
        return from + moved
    }
}
