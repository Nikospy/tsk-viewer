import AppKit
import SwiftUI

/// `TSKVIEWER_SNAPSHOT=/path.png [TSKVIEWER_SELECT=T12] [TSKVIEWER_CHECK_GROUP=1] [TSKVIEWER_QUERY=text]` renders the panel off screen to a PNG and quits.
/// Read-only: it lists and reads tasks, never writes, and takes no focus, so a change can be checked by eye
/// without opening the real panel on the user's screen.
@MainActor
enum Snapshot {
    static func run(model: ViewerModel, path: String, select: String?) {
        NSApp.setActivationPolicy(.prohibited)
        Task {
            await model.refresh()
            model.query = ProcessInfo.processInfo.environment["TSKVIEWER_QUERY"] ?? ""
            if let id = select ?? model.groups.first?.tasks.first?.id { await model.select(id) }
            // Checks are view state only, nothing is written.
            if ProcessInfo.processInfo.environment["TSKVIEWER_CHECK_GROUP"] != nil, let group = model.groups.first {
                model.toggleGroup(group)
            }
            let host = NSHostingView(rootView: ViewerPanel(model: model))
            host.frame = NSRect(origin: .zero, size: Theme.panelSize)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: Theme.panelSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1.5))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            exit(0)
        }
    }
}
