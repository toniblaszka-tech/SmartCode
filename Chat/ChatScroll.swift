import SwiftUI
import UIKit
import SmartCodeKit

/// The one place that scrolls the chat. It watches the native scroll view and, while following, moves it a little
/// towards the newest text on each display frame (up to 120 Hz). The decisions are in `ChatFollow`.
///
/// Before, three SwiftUI `scrollTo` calls (new text, new message, start/end of an answer) and the automatic anchor of the
/// scroll view worked against each other, each with its own animation, on estimated row heights.
@Observable
@MainActor
final class ChatScroll: NSObject {
    /// The arrow that leads back to the newest text.
    private(set) var showsArrow = false
    @ObservationIgnored private var follow = ChatFollow()
    @ObservationIgnored private weak var view: UIScrollView?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: CFTimeInterval = 0
    @ObservationIgnored private var restingFrames = 0
    @ObservationIgnored private var moving = false
    @ObservationIgnored private var layout = Layout()
    @ObservationIgnored private var framesSinceAttach = 0
    /// On the way to the end after sending or tapping the arrow.
    @ObservationIgnored private var returning = false

    private struct Layout: Equatable { var content: CGFloat = 0; var height: CGFloat = 0; var top: CGFloat = 0; var bottom: CGFloat = 0 }

    /// An answer is being written.
    var isLive: Bool {
        get { follow.isLive }
        set { guard follow.isLive != newValue else { return }; follow.isLive = newValue; wake()
            // "Status bar tap = to the top" would fight with following; it works again after the answer.
            view?.scrollsToTop = !newValue
        }
    }

    func attach(_ v: UIScrollView) {
        guard view !== v else { return }
        detach()
        view = v
        v.scrollsToTop = !follow.isLive
        v.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
        // SwiftUI changes these on the main thread.
        watching = [
            v.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
            v.observe(\.contentInset) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
            v.observe(\.bounds) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
        ]
        framesSinceAttach = 0
        changed()
        wake()
    }

    func detach() {
        watching = []
        link?.invalidate(); link = nil
        view?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
        view = nil
    }

    /// New message or arrow: glide to the newest text and follow it.
    func returnToEnd() {
        follow.jumpToEnd()
        returning = true
        if showsArrow { showsArrow = false }
        wake()
    }

    /// The room for the chat changes (keyboard, input field, tab bar).
    func roomChanged() { wake() }

    // MARK: Geometry

    /// Position that shows the newest text (the top when everything fits on the screen).
    private func end(_ v: UIScrollView) -> CGFloat {
        max(-v.adjustedContentInset.top, v.contentSize.height + v.adjustedContentInset.bottom - v.bounds.height)
    }
    private func distance(_ v: UIScrollView) -> CGFloat { end(v) - v.contentOffset.y }
    /// Not `isTracking`: a tap (closing the keyboard, a button) is no scrolling.
    private func isUserMoving(_ v: UIScrollView) -> Bool { v.isDragging || v.isDecelerating }

    private func changed() {
        guard let v = view, !moving else { return }
        let now = layout(of: v)
        let layoutMoved = now != layout
        if now.height != layout.height || now.top != layout.top || now.bottom != layout.bottom { follow.roomChanged() }
        layout = now
        let d = distance(v)
        if isUserMoving(v) {
            follow.userScrolled(offset: v.contentOffset.y, distance: d)
        } else if !layoutMoved, link == nil, !follow.isTouched, d > ChatFollow.pauseDistance {
            // At rest, then moved without a finger and without a layout change: VoiceOver, or a tap on the status bar.
            follow.movedAway(distance: d)
        } else {
            follow.reachedEnd(distance: d)
        }
        updateArrow(d)
        guard layoutMoved else { return }
        // Never move the chat from here: this runs inside the layout. Moving loads other rows, which changes the height again –
        // a long chat then laid itself out forever. The next display frame moves it, once.
        wake()
    }

    private func layout(of v: UIScrollView) -> Layout {
        Layout(content: v.contentSize.height, height: v.bounds.height, top: v.adjustedContentInset.top, bottom: v.adjustedContentInset.bottom)
    }

    private func updateArrow(_ distance: CGFloat) {
        let show = follow.showsArrow(distance: distance)
        if show != showsArrow { showsArrow = show }
    }

    private func move(_ v: UIScrollView, to y: CGFloat) {
        moving = true
        v.contentOffset = CGPoint(x: v.contentOffset.x, y: y)
        moving = false
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        if g.state == .began, let v = view { follow.touchBegan(offset: v.contentOffset.y); wake() }
    }

    // MARK: Frames

    private func wake() {
        restingFrames = 0
        guard link == nil, view != nil else { return }
        let l = CADisplayLink(target: FrameTarget(self), selector: #selector(FrameTarget.frame(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        lastFrame = 0
        link = l
    }

    /// The display link keeps its target alive – this one lets the chat go.
    private final class FrameTarget: NSObject {
        weak var owner: ChatScroll?
        init(_ o: ChatScroll) { owner = o }
        @MainActor @objc func frame(_ l: CADisplayLink) { if let owner { owner.frame(l) } else { l.invalidate() } }
    }

    private func frame(_ l: CADisplayLink) {
        guard let v = view, v.window != nil else { link?.invalidate(); link = nil; return }
        let elapsed = lastFrame > 0 ? l.timestamp - lastFrame : l.duration
        lastFrame = l.timestamp
        framesSinceAttach += 1
        if framesSinceAttach > 20, v.contentSize.height > 0 { follow.opened() }
        let d = distance(v)
        if follow.isTouched {
            if isUserMoving(v) { follow.userScrolled(offset: v.contentOffset.y, distance: d); restingFrames = 0; updateArrow(d); return }
            follow.touchEnded(distance: d)
            updateArrow(d)
        }
        // A resting finger (reading, selecting text) also holds the chat.
        if v.isTracking { restingFrames = 0; return }
        if d < 1 { returning = false }
        if d > -1 { follow.settled() }
        // VoiceOver reads at its own pace: only sending and the arrow move the chat.
        if follow.isLive, !returning, UIAccessibility.isVoiceOverRunning { return }
        if let y = follow.next(offset: v.contentOffset.y, end: end(v), viewport: v.bounds.height, elapsed: elapsed, reduceMotion: AnimationManager.reduceMotion) {
            move(v, to: y)
            restingFrames = 0
            return
        }
        // Nothing to do for a moment: stop drawing frames until something changes.
        restingFrames += 1
        if restingFrames > 20 { link?.invalidate(); link = nil }
    }
}

/// Placed inside the scroll content: hands the enclosing native scroll view to `ChatScroll`.
struct ChatScrollConnector: UIViewRepresentable {
    let scroll: ChatScroll

    final class Finder: UIView {
        var scroll: ChatScroll?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var v = superview
            while let cur = v {
                if let s = cur as? UIScrollView { scroll?.attach(s); return }
                v = cur.superview
            }
        }
    }

    func makeUIView(context: Context) -> Finder {
        let f = Finder()
        f.isUserInteractionEnabled = false
        f.isAccessibilityElement = false
        f.scroll = scroll
        return f
    }
    func updateUIView(_ f: Finder, context: Context) { f.scroll = scroll }
}

// MARK: - Message list

/// The messages of one chat. Its own view that compares equal while the chat is the same, so typing, banners and the
/// toolbar never rebuild it; a streaming answer updates only its own row.
struct MessageListView: View, Equatable {
    let key: ObjectIdentifier
    let vm: ChatViewModel
    let onEdit: (StoredMessage) -> Void
    let onSummary: () -> Void
    @Environment(AppState.self) private var app
    @State private var scroll = ChatScroll()
    /// Messages that were there when the chat opened, except the newest: loaded lazily while scrolling up.
    /// Everything newer has exact heights, so the end of the chat never moves because of an estimate.
    @State private var lazyIDs: Set<UUID>?
    private static let exactCount = 8

    nonisolated static func == (a: MessageListView, b: MessageListView) -> Bool { a.key == b.key }

    var body: some View {
        let messages = vm.messages
        let lazy = lazyIDs ?? Set(messages.dropLast(Self.exactCount).map(\.id))
        let lastID = messages.last?.id
        let project = vm.project
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.xl) {
                let older = messages.filter { lazy.contains($0.id) }
                if !older.isEmpty {
                    LazyVStack(alignment: .leading, spacing: DS.Spacing.xl) {
                        ForEach(older) { row($0, lastID: lastID, project: project) }
                    }
                }
                ForEach(messages.filter { !lazy.contains($0.id) }) { message in
                    row(message, lastID: lastID, project: project)
                        .transition(.opacity)
                }
                WorkingSection(vm: vm, onSummary: onSummary)
            }
            .padding(.horizontal, DS.Spacing.l)
            .padding(.top, DS.Spacing.l)
            .frame(maxWidth: DS.maxReadableWidth)
            .frame(maxWidth: .infinity)
            .background(ChatScrollConnector(scroll: scroll))
            #if DEBUG
            .background(ScrollProbeView())
            #endif
        }
        .modifier(OpensAtEnd())
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .bottom) { ScrollArrow(scroll: scroll) }
        .onGeometryChange(for: CGFloat.self) { $0.size.height - $0.safeAreaInsets.bottom } action: { _ in scroll.roomChanged() }
        .onAppear {
            if lazyIDs == nil { lazyIDs = lazy }
            scroll.isLive = vm.isGenerating
        }
        .onDisappear { scroll.detach() }
        .onChange(of: vm.isGenerating) { _, live in
            scroll.isLive = live
        }
        .onChange(of: vm.sentCount) { _, _ in scroll.returnToEnd() }
    }

    private func row(_ message: StoredMessage, lastID: UUID?, project: Project?) -> some View {
        let isLast = message.id == lastID
        let live = isLast && vm.isGenerating
        let routing = app.settings.data.showRoutingExplanation
        return MessageRow(key: .init(message: ObjectIdentifier(message), isLast: isLast, isGenerating: live, showRouting: routing, project: project?.id)) {
            MessageView(message: message,
                        isLast: isLast,
                        showRouting: routing,
                        onRegenerate: { vm.regenerate() },
                        onEdit: { onEdit(message) },
                        onBranch: { if let id = vm.branch(from: message) { app.openThread(id) } },
                        onRemember: { vm.remember(message.text) },
                        onContinue: { vm.continueAnswer() },
                        project: project,
                        isGenerating: live,
                        live: live ? vm.live : nil)
        }
        .equatable()
        .id(message.id)
    }
}

/// The first position of a chat (iOS 18: known to the scroll view itself, so the newest rows are the first ones built).
private struct OpensAtEnd: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.defaultScrollAnchor(.bottom, for: .initialOffset) } else { content }
    }
}

/// One message; built again only when something it shows has changed (its text is observed by the message itself).
private struct MessageRow: View, Equatable {
    struct Key: Equatable, Sendable { var message: ObjectIdentifier; var isLast: Bool; var isGenerating: Bool; var showRouting: Bool; var project: UUID? }
    let key: Key
    let content: () -> MessageView
    nonisolated static func == (a: MessageRow, b: MessageRow) -> Bool { a.key == b.key }
    var body: some View {
        #if DEBUG
        ScrollProbe.rows += 1
        #endif
        return content()
    }
}

/// "AI is working…" and the live steps. Updates on its own, without the messages above.
private struct WorkingSection: View {
    let vm: ChatViewModel
    let onSummary: () -> Void
    /// Room the status needed. It closes smoothly after the answer – removing it at once would pull the text down.
    @State private var room: CGFloat = 0

    var body: some View {
        // Always part of the list, also when empty: starting and ending an answer adds no extra gap.
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: vm.isGenerating ? 0 : room)
            if vm.isGenerating {
                VStack(alignment: .leading, spacing: DS.Spacing.s) {
                    WorkingStatusView(start: vm.generationStartedAt ?? Date(),
                                      phase: { vm.workPhase(elapsed: $0) },
                                      onCancel: { vm.stop() })
                    // Live steps (thinking, tools >_, files); tap for the full summary.
                    LiveActivityView(entries: vm.activity, onOpen: onSummary)
                        .padding(.leading, DS.Spacing.xs)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            }
        }
        .onChange(of: vm.isGenerating) { _, live in
            guard !live else { return }
            withAnimation(AnimationManager.animation(.build)) { room = 0 }
        }
    }
}

private struct ScrollArrow: View {
    let scroll: ChatScroll

    var body: some View {
        ZStack {
            if scroll.showsArrow {
                Button {
                    scroll.returnToEnd()
                    Haptics.tap()
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(.regularMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.08)))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, DS.Spacing.m)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .accessibilityLabel(String(localized: "Scroll to bottom"))
                .accessibilityIdentifier("scrollToBottom")
            }
        }
        // Animates the button only – never the chat behind it.
        .motion(.quick, value: scroll.showsArrow)
    }
}
