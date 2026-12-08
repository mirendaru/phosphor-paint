import AppKit
import UniformTypeIdentifiers

final class PaintController: NSObject, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate {
    let state = PaintState()
    let doc = PaintDocument(width: 640, height: 480)
    let canvasView: CanvasView
    let content: MainContentView
    let window: XPWindow
    let frameView: FrameView
    private var lastTool: Tool
    private var editingPaletteIndex: Int?

    override init() {
        canvasView = CanvasView(doc: doc, state: state)
        content = MainContentView(state: state, canvas: canvasView)
        let size = NSSize(width: 900, height: 680)
        window = XPWindow(contentRect: NSRect(origin: .zero, size: size), resizable: true)
        frameView = FrameView(title: "untitled - Paint", client: content, isDialog: false, resizable: true)
        lastTool = state.tool
        super.init()

        window.contentView = frameView
        window.minSize = NSSize(width: 360, height: 300)
        window.delegate = self
        window.title = "untitled - Paint"
        window.center()
        content.menuBar.setMenus(buildMenus())

        state.listeners.append { [weak self] in self?.stateChanged() }
        doc.onChange = { [weak self] in self?.updateTitle() }

        canvasView.onCursor = { [weak self] p in self?.content.statusBar.coords = p.map { "\($0.x),\($0.y)" } ?? "" }
        canvasView.onSize = { [weak self] p in self?.content.statusBar.size = p.map { "\($0.x)x\($0.y)" } ?? "" }
        let help: (String?) -> Void = { [weak self] s in self?.content.statusBar.help = s ?? PaintState.defaultHelp }
        content.toolBox.onHelp = help
        content.colorBox.onHelp = help
        content.toolBox.onMagnify = { [weak self] z in self?.canvasView.setZoom(z) }
        content.colorBox.onEditColor = { [weak self] i in self?.editColor(paletteIndex: i) }

        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.frameView.needsDisplay = true
                self?.frameView.titleBar.needsDisplay = true
                self?.frameView.titleBar.subviews.forEach { $0.needsDisplay = true }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            self?.window.invalidateShadow()
            self?.frameView.window?.invalidateCursorRects(for: self!.frameView)
        }
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvasView)
    }

    private func stateChanged() {
        if state.tool != lastTool {
            lastTool = state.tool
            canvasView.toolChanged()
        }
        content.showTextBar = state.tool == .text && textToolbarEnabled && state.textEditing
        content.toolBox.needsDisplay = true
        content.colorBox.needsDisplay = true
        canvasView.refreshTextStyle()
        canvasView.needsDisplay = true
        window.invalidateCursorRects(for: canvasView)
    }

    private var textToolbarEnabled = true

    private func updateTitle() {
        let t = "\(doc.displayName) - Paint"
        frameView.titleBar.title = t
        window.title = t
        window.representedURL = doc.fileURL
    }

    // MARK: Menus

    private func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, help: String? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = self
        i.representedObject = help
        return i
    }

    private func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let m = NSMenu(title: title)
        m.autoenablesItems = true
        m.delegate = self
        items.forEach(m.addItem)
        return m
    }

    func buildMenus() -> [NSMenu] {
        let pgUp = String(Character(UnicodeScalar(NSPageUpFunctionKey)!))
        let pgDn = String(Character(UnicodeScalar(NSPageDownFunctionKey)!))
        let file = menu("File", [
            item("New", #selector(newDocument), "n", help: "Creates a new document."),
            item("Open...", #selector(openDocument), "o", help: "Opens an existing document."),
            item("Save", #selector(saveDocument), "s", help: "Saves the active document."),
            item("Save As...", #selector(saveDocumentAs), "s", [.command, .shift], help: "Saves the active document with a new name."),
            .separator(),
            item("From Scanner or Camera...", nil),
            .separator(),
            item("Print Preview", nil),
            item("Page Setup...", #selector(pageSetup), help: "Changes the page layout."),
            item("Print...", #selector(printDocument), "p", help: "Prints the active document."),
            .separator(),
            item("Send...", nil),
            .separator(),
            item("Set As Background (Tiled)", nil),
            item("Set As Background (Centered)", nil),
            .separator(),
            item("Exit", #selector(exitApp), help: "Quits Paint and prompts to save documents."),
        ])
        let edit = menu("Edit", [
            item("Undo", #selector(undo), "z", help: "Undoes the last action."),
            item("Repeat", #selector(redo), "y", help: "Redoes the previously undone action."),
            .separator(),
            item("Cut", #selector(cutSelection), "x", help: "Cuts the selection and puts it on the Clipboard."),
            item("Copy", #selector(copySelection), "c", help: "Copies the selection and puts it on the Clipboard."),
            item("Paste", #selector(pasteClipboard), "v", help: "Inserts the contents of the Clipboard."),
            item("Clear Selection", #selector(clearSelection), String(Character(UnicodeScalar(NSDeleteCharacter)!)), [], help: "Deletes the selection."),
            item("Select All", #selector(selectAll), "a", help: "Selects everything."),
            .separator(),
            item("Copy To...", #selector(copyTo), help: "Copies the selection to a file."),
            item("Paste From...", #selector(pasteFrom), help: "Pastes a file into the selection."),
        ])
        let zoom = menu("Zoom", [
            item("Normal Size", #selector(zoomNormal), pgUp, help: "Zooms the picture to 100%."),
            item("Large Size", #selector(zoomLarge), pgDn, help: "Zooms the picture to 400%."),
            item("Custom...", #selector(zoomCustom), help: "Zooms the picture."),
            .separator(),
            item("Show Grid", #selector(toggleGrid), "g", help: "Shows or hides the grid."),
        ])
        let zoomItem = NSMenuItem(title: "Zoom", action: nil, keyEquivalent: "")
        zoomItem.submenu = zoom
        let view = menu("View", [
            item("Tool Box", #selector(toggleToolBox), "t", help: "Shows or hides the tool box."),
            item("Color Box", #selector(toggleColorBox), "l", help: "Shows or hides the color box."),
            item("Status Bar", #selector(toggleStatusBar), help: "Shows or hides the status bar."),
            item("Text Toolbar", #selector(toggleTextBar), help: "Shows or hides the text toolbar."),
            .separator(),
            zoomItem,
            item("View Bitmap", #selector(viewBitmap), "f", help: "Displays the entire picture."),
        ])
        let image = menu("Image", [
            item("Flip/Rotate...", #selector(flipRotate), "r", help: "Flips or rotates the picture or a selection."),
            item("Stretch/Skew...", #selector(stretchSkew), "w", help: "Stretches or skews the picture or a selection."),
            item("Invert Colors", #selector(invertColors), "i", help: "Inverts the colors of the picture or a selection."),
            item("Attributes...", #selector(attributes), "e", help: "Changes the attributes of the picture."),
            item("Clear Image", #selector(clearImage), "n", [.command, .shift], help: "Clears the picture or selection."),
            item("Draw Opaque", #selector(toggleOpaque), help: "Makes the current selection either opaque or transparent."),
        ])
        let colors = menu("Colors", [
            item("Edit Colors...", #selector(editColors), help: "Creates a new color."),
        ])
        let help = menu("Help", [
            item("Help Topics", #selector(helpTopics), help: "Displays Help for the current task or command."),
            .separator(),
            item("About Paint", #selector(about), help: "Displays program information, version number, and copyright."),
        ])
        return [file, edit, view, image, colors, help]
    }

    func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Paint")
        appMenu.addItem(item("About Paint", #selector(about), ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide Paint", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let others = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(others)
        appMenu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Paint", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        for m in buildMenus() {
            let it = NSMenuItem(title: m.title, action: nil, keyEquivalent: "")
            it.submenu = m
            main.addItem(it)
        }
        NSApp.mainMenu = main
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        content.statusBar.help = (item?.representedObject as? String) ?? PaintState.defaultHelp
    }

    func menuDidClose(_ menu: NSMenu) {
        content.statusBar.help = PaintState.defaultHelp
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let a = item.action
        if a == #selector(toggleToolBox) { item.state = content.showToolBox ? .on : .off }
        if a == #selector(toggleColorBox) { item.state = content.showColorBox ? .on : .off }
        if a == #selector(toggleStatusBar) { item.state = content.showStatusBar ? .on : .off }
        if a == #selector(toggleTextBar) { item.state = textToolbarEnabled ? .on : .off; return state.tool == .text }
        if a == #selector(toggleGrid) { item.state = canvasView.showGrid ? .on : .off; return canvasView.zoom >= 4 }
        if a == #selector(toggleOpaque) { item.state = state.transparentSelection ? .off : .on }
        if a == #selector(zoomNormal) { return canvasView.zoom != 1 }
        if canvasView.isEditingText && [#selector(cutSelection), #selector(copySelection), #selector(pasteClipboard), #selector(selectAll), #selector(undo), #selector(redo)].contains(a) {
            return true
        }
        if a == #selector(undo) { return doc.canUndo || canvasView.hasSelection }
        if a == #selector(redo) { return doc.canRedo }
        if [#selector(cutSelection), #selector(copySelection), #selector(clearSelection), #selector(copyTo)].contains(a) { return canvasView.hasSelection }
        if a == #selector(pasteClipboard) { return NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil) }
        return true
    }

    // MARK: File

    /// Asks to save unsaved changes; returns false if the user cancelled.
    private func confirmDiscard() -> Bool {
        canvasView.commitText()
        guard doc.isDirty else { return true }
        switch Dialogs.confirmSave(name: doc.displayName, over: window) {
        case 1: return save(as: doc.fileURL == nil)
        case 2: return true
        default: return false
        }
    }

    @objc func newDocument() {
        guard confirmDiscard() else { return }
        canvasView.resetInteraction()
        doc.reset(width: doc.canvas.width, height: doc.canvas.height)
        canvasView.canvasDidChangeExternally()
        updateTitle()
    }

    @objc func openDocument() {
        guard confirmDiscard() else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.message = "Open"
        guard p.runModal() == .OK, let url = p.url else { return }
        open(url: url)
    }

    func open(url: URL) {
        canvasView.resetInteraction()
        do {
            try doc.load(url: url)
            canvasView.zoom = 1
            canvasView.canvasDidChangeExternally()
            updateTitle()
        } catch {
            Dialogs.message(error.localizedDescription, over: window)
        }
    }

    @objc func saveDocument() { _ = save(as: doc.fileURL == nil) }
    @objc func saveDocumentAs() { _ = save(as: true) }

    private func save(as ask: Bool) -> Bool {
        canvasView.commitText()
        canvasView.commitSelection()
        var url = doc.fileURL
        if ask || url == nil {
            guard let u = runSavePanel(name: doc.displayName) else { return false }
            url = u
        }
        do {
            try doc.save(to: url!)
            updateTitle()
            return true
        } catch {
            Dialogs.message(error.localizedDescription, over: window)
            return false
        }
    }

    private func runSavePanel(name: String) -> URL? {
        let p = NSSavePanel()
        let types = PaintDocument.saveTypes
        let popup = NSPopUpButton(frame: NSRect(x: 90, y: 8, width: 260, height: 24), pullsDown: false)
        popup.addItems(withTitles: types.map(\.name))
        let png = types.firstIndex { $0.ext == "png" }!
        popup.selectItem(at: png)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 40))
        let label = NSTextField(labelWithString: "Save as type:")
        label.frame = NSRect(x: 0, y: 12, width: 88, height: 18)
        label.alignment = .right
        accessory.addSubview(label)
        accessory.addSubview(popup)
        p.accessoryView = accessory
        p.allowedContentTypes = [types[png].type]
        p.nameFieldStringValue = name
        let handler = PopupHandler { i in
            p.allowedContentTypes = [types[i].type]
        }
        popup.target = handler
        popup.action = #selector(PopupHandler.changed(_:))
        let r = p.runModal()
        _ = handler
        return r == .OK ? p.url : nil
    }

    private final class PopupHandler: NSObject {
        let f: (Int) -> Void
        init(_ f: @escaping (Int) -> Void) { self.f = f }
        @objc func changed(_ s: NSPopUpButton) { f(s.indexOfSelectedItem) }
    }

    @objc func pageSetup() { NSPageLayout().runModal() }

    @objc func printDocument() {
        canvasView.commitText()
        canvasView.commitSelection()
        guard let img = doc.canvas.image() else { return }
        let iv = NSImageView(frame: NSRect(x: 0, y: 0, width: img.width, height: img.height))
        iv.image = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
        iv.imageScaling = .scaleProportionallyDown
        NSPrintOperation(view: iv).run()
    }

    @objc func exitApp() { window.performClose(nil) }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmDiscard() }

    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }

    // MARK: Edit

    @objc func undo() {
        if canvasView.isEditingText { NSApp.sendAction(Selector(("undo:")), to: nil, from: self); return }
        canvasView.resetInteraction()
        doc.undo()
        canvasView.canvasDidChangeExternally()
    }

    @objc func redo() {
        if canvasView.isEditingText { NSApp.sendAction(Selector(("redo:")), to: nil, from: self); return }
        canvasView.resetInteraction()
        doc.redo()
        canvasView.canvasDidChangeExternally()
    }

    @objc func copySelection() {
        if canvasView.isEditingText { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self); return }
        guard let b = canvasView.selectedBlock(), let cg = b.cgImage() else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: cg, size: NSSize(width: b.w, height: b.h))])
    }

    @objc func cutSelection() {
        if canvasView.isEditingText { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self); return }
        copySelection()
        canvasView.deleteSelection()
    }

    @objc func pasteClipboard() {
        if canvasView.isEditingText { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self); return }
        guard let img = NSPasteboard.general.readObjects(forClasses: [NSImage.self])?.first as? NSImage,
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        canvasView.pasteBlock(PaintDocument.block(from: cg, background: state.secondary))
    }

    @objc func clearSelection() { canvasView.deleteSelection() }

    @objc func selectAll() {
        if canvasView.isEditingText { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self); return }
        canvasView.selectAll()
    }

    @objc func copyTo() {
        guard let b = canvasView.selectedBlock(), let url = runSavePanel(name: "untitled") else { return }
        let tmp = PaintDocument(width: b.w, height: b.h)
        tmp.canvas.paste(PixelBlock(w: b.w, h: b.h, data: b.data, mask: nil), at: IPoint(x: 0, y: 0))
        do { try tmp.save(to: url) } catch { Dialogs.message(error.localizedDescription, over: window) }
    }

    @objc func pasteFrom() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        guard p.runModal() == .OK, let url = p.url,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        canvasView.pasteBlock(PaintDocument.block(from: cg, background: state.secondary))
    }

    // MARK: View

    @objc func toggleToolBox() { content.showToolBox.toggle() }
    @objc func toggleColorBox() { content.showColorBox.toggle() }
    @objc func toggleStatusBar() { content.showStatusBar.toggle() }
    @objc func toggleTextBar() { textToolbarEnabled.toggle(); stateChanged() }
    @objc func zoomNormal() { canvasView.setZoom(1) }
    @objc func zoomLarge() { canvasView.setZoom(4) }
    @objc func zoomCustom() {
        if let z = Dialogs.customZoom(current: canvasView.zoom, over: window) { canvasView.setZoom(z) }
    }
    @objc func toggleGrid() { canvasView.showGrid.toggle() }

    @objc func viewBitmap() {
        canvasView.commitText()
        canvasView.commitSelection()
        guard let img = doc.canvas.image(), let screen = window.screen ?? NSScreen.main else { return }
        let w = BitmapViewer(image: img, screen: screen)
        w.makeKeyAndOrderFront(nil)
    }

    // MARK: Image

    @objc func flipRotate() {
        guard let op = Dialogs.flipRotate(over: window) else { return }
        canvasView.transform { b in
            switch op {
            case .flipH: return b.flippedHorizontally()
            case .flipV: return b.flippedVertically()
            case .rot90: return b.rotated90()
            case .rot180: return b.rotated180()
            case .rot270: return b.rotated270()
            }
        }
    }

    @objc func stretchSkew() {
        guard let v = Dialogs.stretchSkew(over: window) else { return }
        let fill = state.secondary
        canvasView.transform { b in
            var out = b
            if v.h != 100 || v.v != 100 {
                out = out.stretched(toW: max(1, b.w * v.h / 100), h: max(1, b.h * v.v / 100))
            }
            if v.sh != 0 || v.sv != 0 { out = out.skewed(hDeg: Double(v.sh), vDeg: Double(v.sv), fill: fill) }
            return out
        }
    }

    @objc func invertColors() {
        canvasView.transform { b in
            PixelBlock(w: b.w, h: b.h, data: b.data.map(\.inverted), mask: b.mask)
        }
    }

    @objc func attributes() {
        canvasView.commitText()
        canvasView.commitSelection()
        guard let (w, h) = Dialogs.attributes(width: doc.canvas.width, height: doc.canvas.height, over: window),
              w != doc.canvas.width || h != doc.canvas.height else { return }
        doc.pushUndo()
        doc.canvas.resize(width: w, height: h, fill: state.secondary)
        canvasView.canvasDidChangeExternally()
    }

    @objc func clearImage() {
        if canvasView.hasSelection { canvasView.deleteSelection(); return }
        doc.pushUndo()
        doc.canvas.fillAll(state.secondary)
        canvasView.canvasDidChangeExternally()
    }

    @objc func toggleOpaque() { state.transparentSelection.toggle() }

    // MARK: Colors

    @objc func editColors() {
        editColor(paletteIndex: state.palette.firstIndex(of: state.primary))
    }

    private func editColor(paletteIndex: Int?) {
        editingPaletteIndex = paletteIndex
        let p = NSColorPanel.shared
        p.setTarget(self)
        p.setAction(#selector(colorPanelChanged(_:)))
        p.isContinuous = true
        p.showsAlpha = false
        p.color = state.primary.nsColor
        p.title = "Edit Colors"
        p.makeKeyAndOrderFront(nil)
    }

    @objc private func colorPanelChanged(_ p: NSColorPanel) {
        let c = Pixel(p.color)
        if let i = editingPaletteIndex { state.palette[i] = c }
        state.primary = c
    }

    // MARK: Help

    @objc func helpTopics() {
        Dialogs.message("""
        Left-click draws with the foreground color; right-click uses the background color.
        Hold Shift to draw straight lines, squares and circles.
        Curve: drag a line, then click twice to bend it.
        Polygon: drag the first side, click for more points, double-click to finish.
        Option-drag a selection to copy it.
        """, title: "Paint Help", info: true, over: window)
    }

    @objc func about() { Dialogs.about(over: window) }
}

/// Full-screen "View Bitmap" window; any click or key returns.
final class BitmapViewer: NSWindow {
    init(image: CGImage, screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = .screenSaver
        isReleasedWhenClosed = false
        backgroundColor = XP.workspace
        let v = Viewer(frame: NSRect(origin: .zero, size: screen.frame.size))
        v.image = image
        v.onDismiss = { [weak self] in self?.orderOut(nil) }
        contentView = v
        makeFirstResponder(v)
    }

    override var canBecomeKey: Bool { true }

    final class Viewer: NSView {
        var image: CGImage?
        var onDismiss: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            XP.workspace.setFill(); bounds.fill()
            guard let img = image else { return }
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: bounds.height - CGFloat(img.height), width: CGFloat(img.width), height: CGFloat(img.height)))
        }
        override func mouseDown(with event: NSEvent) { onDismiss?() }
        override func rightMouseDown(with event: NSEvent) { onDismiss?() }
        override func keyDown(with event: NSEvent) { onDismiss?() }
    }
}
