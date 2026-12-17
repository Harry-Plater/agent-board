#if canImport(AppKit)
import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

/// A borderless panel that floats over everything, on every Space, and may sit partly off screen.
final class FloatingPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false   // the view draws its own, following the tabs
        hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// Lets the first click on the panel work without activating it first.
final class ClickThroughHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let board = Board()
    var panel: FloatingPanel!

    func applicationDidFinishLaunching(_ note: Notification) {
        let m = Size.margin
        let size = NSSize(width: Size.panelW + 2 * m, height: Size.panelH + 2 * m)
        panel = FloatingPanel(size: size)
        panel.contentView = ClickThroughHost(rootView: BoardView(board: board))
        board.onMove = { [weak self] x, y in
            self?.panel.setFrameOrigin(NSPoint(x: x - m, y: Board.primaryTop - (y - m) - size.height))
        }
        board.onMove(board.x.x, board.y.x)
        board.reload()
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.board.covered = !self.panel.occlusionState.contains(.visible)
            }
        }
        // Clicking anywhere off the panel tucks it away. Global monitors only see clicks in other apps, never our own.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.board.tuckAway() }
        }
        UNUserNotificationCenter.current().delegate = self
        // Open at login is on by default: turned on once, the first time. Right-click turns it off.
        if !UserDefaults.standard.bool(forKey: "loginSet") {
            UserDefaults.standard.set(true, forKey: "loginSet")
            board.setOpenAtLogin(true)
        }

        // shortcut: polls the session files every second; switch to file events if it ever shows in Activity Monitor.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.board.reload() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.board.settle(give: false) }
        }
    }

    // Clicking an approval notification brings the panel out, where the card is.
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        await MainActor.run { board.bringOut() }
    }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .sound] }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
#else
print("Agent Board runs on macOS only.")
#endif
