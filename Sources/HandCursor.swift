import AppKit
import SwiftUI

private struct CursorTarget {
    let bounds: Anchor<CGRect>
    var clips: [Anchor<CGRect>] = []
}

private struct CursorTargets: PreferenceKey {
    static let defaultValue: [CursorTarget] = []
    static func reduce(value: inout [CursorTarget], nextValue: () -> [CursorTarget]) {
        value.append(contentsOf: nextValue())
    }
}

private struct ClickableCursor: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        content.anchorPreference(key: CursorTargets.self, value: .bounds) { enabled ? [CursorTarget(bounds: $0)] : [] }
    }
}

extension View {
    func handCursor() -> some View { modifier(ClickableCursor()) }

    func clipHandCursors() -> some View {
        transformAnchorPreference(key: CursorTargets.self, value: .bounds) { targets, clip in
            for i in targets.indices { targets[i].clips.append(clip) }
        }
    }

    func reportHandCursors(to window: RelayWindow) -> some View {
        backgroundPreferenceValue(CursorTargets.self) { [weak window] targets in
            GeometryReader { geometry in
                let rects = targets.compactMap { target -> CGRect? in
                    let rect = target.clips.reduce(geometry[target.bounds]) { $0.intersection(geometry[$1]) }
                    return rect.isEmpty ? nil : rect
                }
                Color.clear.onAppear { window?.updateHandRects(rects) }
                    .onChange(of: rects) { window?.updateHandRects($0) }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

// Register on the existing hosting view. Adding native views over SwiftUI controls can
// intercept clicks even when the represented NSView itself returns nil from hitTest.
final class RelayHostingView<Content: View>: NSHostingView<Content> {
    override func resetCursorRects() {
        super.resetCursorRects()
        guard let relay = window as? RelayWindow else { return }
        for var rect in relay.handRects {
            if !isFlipped { rect.origin.y = bounds.maxY - rect.maxY }
            addCursorRect(rect, cursor: .pointingHand)
        }
    }
}

// Native buttons, SwiftUI controls and text fields share one window. Resolve hover after
// normal event dispatch, so a hosting view's default arrow cannot overwrite a button cursor.
class RelayWindow: NSWindow {
    fileprivate(set) var handRects: [CGRect] = []
    private var showingHand = false
    private var pendingRefresh = false

    func updateHandRects(_ rects: [CGRect]) {
        guard rects != handRects else { return }
        handRects = rects
        if let contentView { invalidateCursorRects(for: contentView) }
        guard !pendingRefresh else { return }
        pendingRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingRefresh = false
            guard self.isKeyWindow, self.isVisible, let content = self.contentView else { return }
            let point = self.mouseLocationOutsideOfEventStream
            if content.bounds.contains(content.convert(point, from: nil)) { self.applyCursor(at: point) }
        }
    }

    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        switch event.type {
        case .mouseMoved, .cursorUpdate, .scrollWheel:
            if isKeyWindow { applyCursor(at: event.locationInWindow) }
        default: break
        }
    }

    private func applyCursor(at point: NSPoint) {
        guard let content = contentView else { return }
        var local = content.convert(point, from: nil)
        if !content.isFlipped { local.y = content.bounds.maxY - local.y }
        let active = handRects.contains { $0.contains(local) }
        if active {
            NSCursor.pointingHand.set()
        } else if showingHand {
            // Ask the actual control for its normal cursor, including the I-beam over editors.
            NSCursor.arrow.set()
            if let event = NSEvent.enterExitEvent(with: .cursorUpdate, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber,
                    context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
                content.hitTest(content.superview?.convert(point, from: nil) ?? point)?.cursorUpdate(with: event)
            }
        }
        showingHand = active
    }
}

private final class SheetButtonCursor: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func resetCursorRects() {
        super.resetCursorRects()
        let rect = bounds.intersection(visibleRect)
        if !rect.isEmpty { addCursorRect(rect, cursor: .pointingHand) }
    }
}

// SwiftUI presents macOS alerts using native sheet buttons, outside the hosting view.
@MainActor func installSheetButtonCursors(in view: NSView) {
    if let button = view as? NSButton {
        guard button.isEnabled, !button.subviews.contains(where: { $0 is SheetButtonCursor }) else { return }
        let region = SheetButtonCursor(frame: button.bounds)
        region.autoresizingMask = [.width, .height]
        region.setAccessibilityElement(false)
        button.addSubview(region)
    } else {
        view.subviews.forEach(installSheetButtonCursors)
    }
}
