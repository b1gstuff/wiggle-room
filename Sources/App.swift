import AppKit
import SwiftUI

@main @MainActor
final class WiggleRoomApp: NSObject, NSApplicationDelegate {
    private var status: NSStatusItem!
    private let popover = NSPopover()
    private let storage = Storage()
    private var timer: Timer?

    static func main() {
        if let result = Console.dispatch(Array(CommandLine.arguments.dropFirst())) { exit(result) }
        let app = NSApplication.shared
        let delegate = WiggleRoomApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func menuMark() -> NSImage {
        // A template lets macOS pick the foreground on any menu bar.
        let image = NSImage(size: NSSize(width: 19, height: 17), flipped: true) { _ in
            let mark = NSBezierPath()
            mark.move(to: NSPoint(x: 0.65, y: 7.86))
            mark.curve(to: NSPoint(x: 4.33, y: 7.56), controlPoint1: NSPoint(x: 0.65, y: 5.17), controlPoint2: NSPoint(x: 3.94, y: 4.89))
            mark.curve(to: NSPoint(x: 6.6, y: 8.52), controlPoint1: NSPoint(x: 4.65, y: 9.52), controlPoint2: NSPoint(x: 5.64, y: 10.38))
            mark.curve(to: NSPoint(x: 9.23, y: 6.11), controlPoint1: NSPoint(x: 7.4, y: 6.95), controlPoint2: NSPoint(x: 7.95, y: 6.11))
            mark.curve(to: NSPoint(x: 11.62, y: 8.37), controlPoint1: NSPoint(x: 10.65, y: 6.11), controlPoint2: NSPoint(x: 11.06, y: 7.01))
            mark.curve(to: NSPoint(x: 13.71, y: 8.38), controlPoint1: NSPoint(x: 12.26, y: 9.9), controlPoint2: NSPoint(x: 13.07, y: 9.76))
            mark.curve(to: NSPoint(x: 14.86, y: 5.01), controlPoint1: NSPoint(x: 14.23, y: 7.25), controlPoint2: NSPoint(x: 14.39, y: 6.32))
            mark.curve(to: NSPoint(x: 18.36, y: 5.71), controlPoint1: NSPoint(x: 15.56, y: 3.01), controlPoint2: NSPoint(x: 18.64, y: 3.63))
            mark.curve(to: NSPoint(x: 12.37, y: 14.11), controlPoint1: NSPoint(x: 17.92, y: 9.22), controlPoint2: NSPoint(x: 15.21, y: 14.11))
            mark.curve(to: NSPoint(x: 9.06, y: 11.27), controlPoint1: NSPoint(x: 10.02, y: 14.11), controlPoint2: NSPoint(x: 9.98, y: 11.27))
            mark.curve(to: NSPoint(x: 4.85, y: 14.21), controlPoint1: NSPoint(x: 8.2, y: 11.27), controlPoint2: NSPoint(x: 7.75, y: 14.21))
            mark.curve(to: NSPoint(x: 0.65, y: 7.86), controlPoint1: NSPoint(x: 2.4, y: 14.21), controlPoint2: NSPoint(x: 0.65, y: 11.34))
            mark.close()
            NSColor.black.setFill()
            mark.fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            button.target = self
            button.action = #selector(toggle)
            button.image = Self.menuMark()
            button.image?.isTemplate = true
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
        let controller = NSHostingController(rootView: Panel(model: storage))
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        storage.panelActive = { [weak self] active in self?.popover.behavior = active ? .applicationDefined : .transient }
        storage.statusChanged = { [weak self] in self?.refreshTitle() }
        refreshTitle()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.storage.idle else { return }
                self.storage.updateDisk()
                if !self.popover.isShown, self.storage.page == .home, !self.storage.signingIn,
                   self.storage.downloadsURL == nil, self.storage.toolsURL == nil,
                   self.storage.upkeep.runIfDue(self.storage) { return }
                self.storage.insight.pollReview()
                if self.storage.page == .home, !self.popover.isShown,
                   self.storage.downloadsURL == nil, self.storage.toolsURL == nil,
                   let checked = self.storage.scan?.checked, !Calendar.current.isDateInToday(checked) {
                    self.storage.refresh()
                }
            }
        }
        timer?.tolerance = 4
        storage.refresh()
    }

    func refreshTitle() {
        guard let button = status?.button else { return }
        let free = storage.capacity.map { space($0.free, short: true) }
        let value = storage.insight.barPercent
            ? storage.capacity.map { String(StorageFacts.percent($0)) + "%" } : free
        button.title = storage.number ? " " + (value ?? "—") : ""
        button.imagePosition = storage.number ? .imageLeading : .imageOnly
        button.toolTip = free.map { "Wiggle Room · \($0) free" } ?? "Wiggle Room"
        button.setAccessibilityLabel(button.toolTip)
    }

    @objc func toggle() {
        if popover.isShown {
            if storage.idle || storage.stage == .scanning { popover.performClose(nil) }
            return
        }
        guard let button = status.button else { return }
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        storage.open()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { toggle() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if storage.stage == .planning || storage.stage == .cleaning || storage.stage == .reviewing { return .terminateCancel }
        return .terminateNow
    }
}
