import Cocoa
import SwiftUI
import UniformTypeIdentifiers

/// Owns the menu-bar icon, the panel that opens from it, the on-screen HUD, the snippet
/// editor window and the snippet import/export dialogs.
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let model = AppModel()
    private let popover = NSPopover()
    private let hud = HUDController()
    private let snippetEditor = SnippetEditorController()
    private var previousApp: NSRunningApplication?
    private var refreshTimer: Timer?
    private var outsideClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(statusItemClicked(_:))
        }

        let hosting = NSHostingController(rootView: PanelView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.delegate = self

        model.onAppearanceChange = { [weak self] in
            self?.updateIcon()
        }
        model.closePanel = { [weak self] in
            guard let self = self, self.popover.isShown else { return false }
            self.closePopover(returnFocus: true)
            return true
        }
        model.onHUDChange = { [weak self] content in
            if let content = content {
                self?.hud.show(content)
            } else {
                self?.hud.hide()
            }
        }
        model.onEditSnippet = { [weak self] snippet, isNew in
            guard let self = self else { return }
            // The editor takes focus itself; the panel just closes.
            if self.popover.isShown {
                self.popover.close()
            }
            self.snippetEditor.open(snippet, isNew: isNew, model: self.model)
        }
        snippetEditor.onClose = { [weak self] in
            self?.returnFocus()
        }
        model.onExportSnippets = { [weak self] in
            self?.exportSnippets()
        }
        model.onImportSnippets = { [weak self] in
            self?.importSnippets()
        }
        installEditMenu()
        updateIcon()

        if !AXIsProcessTrusted() {
            model.promptForAccessibility()
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        // The panel takes keyboard focus, so never open it mid-typing: a click stops instead.
        if model.isTyping {
            model.stopTyping()
            return
        }
        model.cancelConfirmation()
        if popover.isShown {
            closePopover(returnFocus: true)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }

        // Remember which app had focus so it can get focus back when the panel closes.
        let front = NSWorkspace.shared.frontmostApplication
        if let front = front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }

        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()

        // Keep clipboard size, warnings and permission state current while the panel is open.
        let model = self.model
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            model.refresh()
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            self?.popover.performClose(nil)
        }
    }

    private func closePopover(returnFocus shouldReturnFocus: Bool) {
        popover.close()
        if shouldReturnFocus {
            returnFocus()
        }
    }

    private func returnFocus() {
        if let app = previousApp, !app.isTerminated {
            app.activate(options: [])
        }
    }

    // MARK: Snippet backup

    private func exportSnippets() {
        if popover.isShown {
            popover.close()
        }
        let panel = NSSavePanel()
        panel.title = "Export Snippets"
        panel.message = "The file is plain text: anyone who opens it can read the snippets."
        panel.nameFieldStringValue = "ClipTyper Snippets.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            if let problem = model.exportSnippets(to: url) {
                showAlert("Could not export snippets", problem, style: .warning)
            }
        }
        returnFocus()
    }

    private func importSnippets() {
        if popover.isShown {
            popover.close()
        }
        let panel = NSOpenPanel()
        panel.title = "Import Snippets"
        panel.message = "Choose a file made with Export Snippets. Snippets already here are kept."
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            let result = model.importSnippets(from: url)
            if result.ok {
                showAlert("Snippets imported", result.message, style: .informational)
            } else {
                showAlert("Could not import snippets", result.message, style: .warning)
            }
        }
        returnFocus()
    }

    private func showAlert(_ title: String, _ message: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func popoverDidClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        model.stopRecording()
    }

    /// A menu-bar app shows no menus, but text fields only get ⌘C, ⌘V, ⌘Z and friends from a
    /// main menu. This one is never visible; it just makes those shortcuts work in the editor.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let main = NSMenu()
        for submenu in [edit, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let name = model.isTyping ? "keyboard.fill" : "keyboard"
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: "ClipTyper") {
            button.image = image
            button.title = model.isTyping ? " \(Int(model.progress * 100))%" : ""
        } else {
            button.image = nil
            button.title = model.isTyping ? "⌨︎ \(Int(model.progress * 100))%" : "⌨︎"
        }
        // Dimmed icon = shortcut switched off.
        button.appearsDisabled = !model.enabled
    }
}
