import AppKit
import SwiftUI

/// A borderless panel that can take keyboard focus (for notes) without
/// activating the app or stealing focus from the frontmost window.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the panel that sits over the notch (or the top center of the screen on
/// Macs without one) and grows into the full Storage Charts view.
@MainActor
final class NotchController: ObservableObject {
    @Published private(set) var expanded = false
    @Published private(set) var notchSize = CGSize(width: 200, height: 32)
    @Published private(set) var hasNotch = false

    let expandedSize = CGSize(width: 860, height: 600)
    /// Room around the expanded shape so its shadow is not clipped.
    private let shadowPadding = CGSize(width: 60, height: 40)

    let store: StorageStore
    private let panel: NotchPanel
    private var pinnedByUser = false
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var monitors: [Any] = []

    init(store: StorageStore) {
        self.store = store
        panel = NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        let root = NotchRootView()
            .environmentObject(self)
            .environmentObject(store)
            .environmentObject(store.notes)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        // The hosting view sits inside a plain container rather than being
        // the window's content view. As the content view, SwiftUI animates
        // the window to fit its content after every layout, which re-grew
        // the panel to full size right after it closed and left it stuck
        // on screen. Nested, it cannot touch the window frame.
        let container = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container

        measure()
        place()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.measure()
                self?.place()
            }
        }

        // Hover tracking through event monitors, so it works while the panel
        // is not key and the app is in the background.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            Task { @MainActor in self?.trackMouse() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .mouseExited], handler: { [weak self] event in
            Task { @MainActor in self?.trackMouse() }
            return event
        }) { monitors.append(m) }

        // A click anywhere outside the app closes the panel.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            Task { @MainActor in self?.collapse(force: true) }
        }) { monitors.append(m) }

        // Any other app coming forward (a click on its window, the desktop,
        // the Dock, Command-Tab) closes it as well, independent of event
        // monitors.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            Task { @MainActor in self?.collapse(force: true) }
        }

        // Escape closes it too.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.keyCode == 53, self.expanded else { return event }
            if self.store.editingNoteFor != nil || self.store.pendingPermanentDelete != nil || self.store.confirmingCleanAll {
                self.store.cancelInteraction()
            } else {
                self.collapse(force: true)
            }
            return nil
        }) { monitors.append(m) }
    }

    // MARK: Geometry

    private var screen: NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func measure() {
        let s = screen
        if s.safeAreaInsets.top > 0, let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea {
            hasNotch = true
            notchSize = CGSize(width: s.frame.width - left.width - right.width, height: s.safeAreaInsets.top)
        } else {
            hasNotch = false
            let menuBar = max(s.frame.maxY - s.visibleFrame.maxY, 24)
            notchSize = CGSize(width: 200, height: menuBar)
        }
    }

    private func place() {
        let s = screen
        let size = expanded
            ? CGSize(width: expandedSize.width + shadowPadding.width, height: expandedSize.height + shadowPadding.height)
            : notchSize
        let frame = NSRect(
            x: s.frame.midX - size.width / 2,
            y: s.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        panel.setFrame(frame, display: true)
    }

    // MARK: Expand and collapse

    var isPinned: Bool {
        pinnedByUser || store.editingNoteFor != nil || store.pendingPermanentDelete != nil || store.confirmingCleanAll || store.confirmingEmptyTrash || store.pendingConfirm != nil
    }

    func expand(pinned: Bool) {
        expandWork?.cancel()
        collapseWork?.cancel()
        if pinned { pinnedByUser = true }
        guard !expanded else { return }
        expanded = true
        place()
        // Draw the collapsed shape at the new frame first, then grow it.
        expanded = false
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { self.expanded = true }
        }
        panel.makeKeyAndOrderFront(nil)
        store.refreshVolume()
        if store.root == nil && !store.scanning { store.open() }
    }

    func collapse(force: Bool) {
        expandWork?.cancel()
        guard expanded else { return }
        if !force && isPinned { return }
        if force { store.cancelInteraction() }
        pinnedByUser = false
        withAnimation(.spring(response: 0.36, dampingFraction: 0.9)) { expanded = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
            guard let self, !self.expanded else { return }
            self.place()
        }
    }

    private var mouseInside = false

    /// The live shape on screen: the notch when collapsed, the open panel when expanded.
    private var activeRect: NSRect {
        let s = screen
        let size = expanded ? expandedSize : CGSize(width: notchSize.width + 20, height: notchSize.height + 4)
        return NSRect(x: s.frame.midX - size.width / 2, y: s.frame.maxY - size.height, width: size.width, height: size.height)
    }

    private func trackMouse() {
        let inside = activeRect.contains(NSEvent.mouseLocation)
        guard inside != mouseInside else { return }
        mouseInside = inside
        hover(inside)
    }

    /// Hovering the notch opens the panel after a short dwell; leaving the
    /// open panel closes it unless the user pinned it or is mid-action.
    func hover(_ inside: Bool) {
        if inside {
            collapseWork?.cancel()
            guard !expanded else { return }
            let work = DispatchWorkItem { [weak self] in self?.expand(pinned: false) }
            expandWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
        } else {
            expandWork?.cancel()
            guard expanded, !isPinned else { return }
            let work = DispatchWorkItem { [weak self] in self?.collapse(force: false) }
            collapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }
    }

    func pin() { pinnedByUser = true }
}
