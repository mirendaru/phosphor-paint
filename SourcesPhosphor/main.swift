import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: PaintController!
    private var pendingOpen: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Native bits (menus, pop-ups, radio buttons, the colour panel) follow the dark shell.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.applicationIconImage = AppDelegate.makeAppIcon()
        controller = PaintController()
        controller.installMainMenu()
        controller.show()
        if let u = pendingOpen { controller.open(url: u) }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let u = urls.first else { return }
        if let c = controller { c.open(url: u) } else { pendingOpen = u }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        controller.windowShouldClose(controller.window) ? .terminateNow : .terminateCancel
    }

    /// Dock icon: the one-colour pixel-art paint icon on a dark tile with corner marks.
    static func makeAppIcon() -> NSImage {
        let size: CGFloat = 512
        return NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
            let tile = r.insetBy(dx: 48, dy: 48)
            Phos.fill(tile, Phos.panel)
            Phos.frame(tile.insetBy(dx: 14, dy: 14), Phos.amberDim)
            Phos.glow(radius: 14) { Phos.corners(tile, Phos.amber, len: 70, width: 12) }
            PhosIcons.image(Icons.appArt, scale: 1).draw(in: NSRect(x: 116, y: 116, width: 280, height: 280), from: .zero,
                                                           operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
            return true
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
