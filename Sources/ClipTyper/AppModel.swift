import Cocoa
import Carbon.HIToolbox
import ServiceManagement

/// The app's state and behaviour: saved settings, the global shortcuts, snippets, and the whole
/// "type the clipboard" flow. The panel reads and changes it; the app delegate listens to it
/// to update the menu-bar icon and the on-screen HUD, and to show windows and file dialogs.
final class AppModel: ObservableObject {
    /// What the app is doing right now.
    private enum Phase {
        case idle
        /// A warning is on screen, waiting for a second press of the shortcut (or Esc).
        case confirming
        case typing
    }

    private enum HotKeyID {
        static let main: UInt32 = 1
        static let escape: UInt32 = 2
        /// ⌃⌥1 to ⌃⌥9 use 101 to 109.
        static let firstSnippet: UInt32 = 101
    }

    /// One thing to type, and where it came from.
    private struct TypingRequest {
        var text: String
        /// Clipboard version when it was asked for, so "clear after typing" never wipes
        /// something copied since.
        var changeCount: Int
        /// True for the clipboard, false for a snippet. A snippet never clears the clipboard.
        var fromClipboard: Bool
        /// The snippet's name for the status line; nil for the clipboard.
        var label: String?
        /// The global shortcut that asked for it; nil for a button in the panel.
        var trigger: UInt32?
        /// That shortcut's keys: typing waits for them to be released, and warnings name them.
        var triggerShortcut: Shortcut?
    }

    private let defaults = UserDefaults.standard
    private let hotKeys = HotKeyCenter()
    private let typer = Typer()
    private var phase = Phase.idle
    private var recordMonitor: Any?

    // Clipboard analysis shown in the panel, recalculated only when its inputs change.
    private var analysisKey = ""
    private var analysis = TextAnalysis()

    /// What a warning on screen is waiting to type, until its shortcut is pressed again.
    private var pending: TypingRequest?
    private var confirmTimeout: DispatchWorkItem?
    /// What is being typed right now.
    private var current: TypingRequest?
    /// Stops typing when another app comes to the front.
    private let focusGuard = FocusGuard()
    /// The app that came to the front and stopped the current run, if that is what happened.
    private var focusLostTo: String?
    private var hudHide: DispatchWorkItem?

    /// Called when the menu-bar icon should be redrawn.
    var onAppearanceChange: (() -> Void)?
    /// Closes the panel if it is open and hands focus back. Returns true if it was open.
    var closePanel: (() -> Bool)?
    /// Called when the on-screen HUD should change; nil means hide it.
    var onHUDChange: ((HUDContent?) -> Void)?
    /// Opens the snippet editor window with this snippet; the flag says whether it is new.
    var onEditSnippet: ((Snippet, Bool) -> Void)?
    /// Asks where to save a snippet backup, then calls `exportSnippets(to:)`.
    var onExportSnippets: (() -> Void)?
    /// Asks for a snippet backup file, then calls `importSnippets(from:)`.
    var onImportSnippets: (() -> Void)?

    private var hud: HUDContent? {
        didSet { onHUDChange?(hud) }
    }

    // MARK: Settings (saved automatically)

    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "enabled")
            if !enabled { cancelConfirmation() }
            applyHotKeys()
            onAppearanceChange?()
        }
    }
    @Published var shortcut: Shortcut {
        didSet {
            defaults.set(Int(shortcut.keyCode), forKey: "hotKeyCode")
            defaults.set(Int(shortcut.modifiers), forKey: "hotKeyModifiers")
            applyHotKeys()
        }
    }
    @Published var mode: TypingMode {
        didSet {
            defaults.set(mode.rawValue, forKey: "mode")
            refresh()
        }
    }
    @Published var delayMs: Double {
        didSet {
            defaults.set(Int(delayMs), forKey: "delayMs")
            refresh()
        }
    }
    @Published var startDelaySeconds: Int {
        didSet { defaults.set(startDelaySeconds, forKey: "startDelaySeconds") }
    }
    @Published var tabsToSpaces: Bool {
        didSet {
            defaults.set(tabsToSpaces, forKey: "tabsToSpaces")
            refresh()
        }
    }
    @Published var returnAtEnd: Bool {
        didSet {
            defaults.set(returnAtEnd, forKey: "returnAtEnd")
            refresh()
        }
    }
    @Published var clearClipboardAfter: Bool {
        didSet { defaults.set(clearClipboardAfter, forKey: "clearClipboardAfter") }
    }
    /// Line breaks typed as Shift+Return. See `shiftReturnFlags`.
    @Published var powerShellMode: Bool {
        didSet { defaults.set(powerShellMode, forKey: "powerShellMode") }
    }
    /// Shows the Snippets card in the panel. Turning it off keeps the snippets.
    @Published var snippetsEnabled: Bool {
        didSet {
            defaults.set(snippetsEnabled, forKey: "snippetsEnabled")
            applyHotKeys()
        }
    }
    /// In panel order; the first nine get ⌃⌥1 to ⌃⌥9.
    @Published var snippets: [Snippet] {
        didSet {
            defaults.set(encodeSnippets(snippets), forKey: "snippets")
            applyHotKeys()
        }
    }
    @Published var launchAtLogin: Bool

    // MARK: Live state

    @Published var isTyping = false
    @Published var progress = 0.0
    /// The line under the Type Clipboard button: the outcome of the last attempt.
    @Published var statusText = "Ready" {
        didSet { statusChangeCount = NSPasteboard.general.changeCount }
    }
    /// Clipboard version that `statusText` was written for. See `refresh()`.
    private var statusChangeCount = -1
    @Published var isRecording = false
    @Published var recordHint = ""
    @Published var hotKeyRegistered = true
    /// The shortcut shown next to each snippet that has one (⌃⌥1 to ⌃⌥9), by snippet id.
    @Published var snippetShortcutLabels: [UUID: String] = [:]
    @Published var accessibilityGranted = false
    @Published var clipboardCharacters = 0
    @Published var clipboardLines = 0
    @Published var clipboardWarnings: [String] = []

    init() {
        let stored = UserDefaults.standard
        stored.register(defaults: [
            "enabled": true,
            "hotKeyCode": kVK_ANSI_V,
            "hotKeyModifiers": controlKey | optionKey,
            "mode": TypingMode.keyCodes.rawValue,
            "delayMs": 5,
            "startDelaySeconds": 0,
            "tabsToSpaces": true,
            "returnAtEnd": false,
            "clearClipboardAfter": false,
            "powerShellMode": false,
            "snippetsEnabled": false,
        ])
        enabled = stored.bool(forKey: "enabled")
        shortcut = Shortcut(keyCode: UInt32(stored.integer(forKey: "hotKeyCode")),
                            modifiers: UInt32(stored.integer(forKey: "hotKeyModifiers")))
        mode = TypingMode(rawValue: stored.string(forKey: "mode") ?? "") ?? .keyCodes
        delayMs = Double(max(1, stored.integer(forKey: "delayMs")))
        startDelaySeconds = stored.integer(forKey: "startDelaySeconds")
        tabsToSpaces = stored.bool(forKey: "tabsToSpaces")
        returnAtEnd = stored.bool(forKey: "returnAtEnd")
        clearClipboardAfter = stored.bool(forKey: "clearClipboardAfter")
        powerShellMode = stored.bool(forKey: "powerShellMode")
        snippetsEnabled = stored.bool(forKey: "snippetsEnabled")
        snippets = decodeSnippets(stored.data(forKey: "snippets"))
        launchAtLogin = SMAppService.mainApp.status == .enabled

        applyHotKeys()
        refresh()
    }

    // MARK: Hot keys

    /// Registers the main shortcut, and ⌃⌥1 to ⌃⌥9 for the first nine snippets when snippets
    /// are on. Called whenever anything they depend on changes. The "Shortcut on" switch covers
    /// all of them; while a new shortcut is being recorded none is active.
    private func applyHotKeys() {
        let active = enabled && !isRecording
        if active {
            hotKeyRegistered = hotKeys.register(id: HotKeyID.main, shortcut: shortcut) { [weak self] in
                self?.hotKeyPressed(HotKeyID.main)
            }
        } else {
            hotKeys.unregister(id: HotKeyID.main)
        }

        var labels: [UUID: String] = [:]
        for index in 0..<snippetShortcutKeys.count {
            let id = HotKeyID.firstSnippet + UInt32(index)
            hotKeys.unregister(id: id)
            // The main shortcut wins if it was set to one of these combinations.
            guard active, snippetsEnabled, index < snippets.count,
                  let combo = snippetShortcut(at: index), combo != shortcut else { continue }
            let registered = hotKeys.register(id: id, shortcut: combo) { [weak self] in
                self?.hotKeyPressed(id)
            }
            if registered {
                labels[snippets[index].id] = shortcutLabel(combo)
            }
        }
        if labels != snippetShortcutLabels {
            snippetShortcutLabels = labels
        }
    }

    /// Esc is only a global shortcut while there is something to stop or cancel. The rest of
    /// the time it reaches other apps as usual.
    private func setEscapeHotKey(_ on: Bool) {
        if on {
            let escape = Shortcut(keyCode: UInt32(kVK_Escape), modifiers: 0)
            hotKeys.register(id: HotKeyID.escape, shortcut: escape) { [weak self] in
                self?.escapePressed()
            }
        } else {
            hotKeys.unregister(id: HotKeyID.escape)
        }
    }

    /// The main shortcut or a snippet shortcut. While typing, any of them stops it.
    private func hotKeyPressed(_ trigger: UInt32) {
        switch phase {
        case .typing:
            typer.cancel()
        case .confirming:
            if let request = pending, request.trigger == trigger {
                // Second press of the same shortcut: the warning was seen, go ahead.
                endConfirmation()
                startTyping(request)
            } else {
                // A different shortcut: drop the waiting one and start over with this one.
                cancelConfirmation()
                begin(trigger: trigger)
            }
        case .idle:
            begin(trigger: trigger)
        }
    }

    private func escapePressed() {
        switch phase {
        case .typing:
            typer.cancel()
        case .confirming:
            cancelConfirmation()
        case .idle:
            break
        }
    }

    // MARK: Typing

    /// "Type Clipboard" in the panel. The panel already shows any warnings, so no second step.
    func typeFromPanel() {
        switch phase {
        case .typing:
            typer.cancel()
            return
        case .confirming:
            cancelConfirmation()
        case .idle:
            break
        }
        guard checkAccessibility(), let request = clipboardRequest(trigger: nil, triggerShortcut: nil) else {
            return
        }
        startTyping(request)
    }

    func stopTyping() {
        typer.cancel()
    }

    /// True if ClipTyper may press keys; otherwise says so and asks for the permission.
    private func checkAccessibility() -> Bool {
        if AXIsProcessTrusted() {
            return true
        }
        accessibilityGranted = false
        statusText = "Needs Accessibility permission"
        promptForAccessibility()
        return false
    }

    /// A global shortcut was pressed while idle: check the text, then type it or show warnings.
    private func begin(trigger: UInt32) {
        guard checkAccessibility(), let request = request(for: trigger) else { return }
        let found = analyzeText(request.text, mode: mode, tabsToSpaces: tabsToSpaces, returnAtEnd: returnAtEnd)
        let warnings = typingWarnings(analysis: found, mode: mode,
                                      capsLockOn: capsLockIsOn(), delayMs: Int(delayMs))
        if warnings.isEmpty {
            startTyping(request)
        } else {
            askToConfirm(request, warnings: warnings)
        }
    }

    /// What a global shortcut asks to type: the clipboard for the main one, a snippet for ⌃⌥1-9.
    private func request(for trigger: UInt32) -> TypingRequest? {
        if trigger == HotKeyID.main {
            return clipboardRequest(trigger: trigger, triggerShortcut: shortcut)
        }
        guard trigger >= HotKeyID.firstSnippet else { return nil }
        let index = Int(trigger - HotKeyID.firstSnippet)
        guard index < snippets.count, let combo = snippetShortcut(at: index) else { return nil }
        return snippetRequest(snippets[index], trigger: trigger, triggerShortcut: combo)
    }

    /// The clipboard as something to type, or nil (with a beep and a note) if it has no text.
    private func clipboardRequest(trigger: UInt32?, triggerShortcut: Shortcut?) -> TypingRequest? {
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else {
            statusText = "Clipboard has no text"
            if trigger != nil {
                flashHUD(.message("Clipboard has no text"), seconds: 1.6)
            }
            NSSound.beep()
            return nil
        }
        return TypingRequest(text: text, changeCount: changeCount, fromClipboard: true,
                             label: nil, trigger: trigger, triggerShortcut: triggerShortcut)
    }

    private func snippetRequest(_ snippet: Snippet, trigger: UInt32?, triggerShortcut: Shortcut?) -> TypingRequest? {
        guard !snippet.text.isEmpty else {
            NSSound.beep()
            return nil
        }
        return TypingRequest(text: snippet.text, changeCount: NSPasteboard.general.changeCount,
                             fromClipboard: false, label: snippetDisplayName(snippet),
                             trigger: trigger, triggerShortcut: triggerShortcut)
    }

    private func startTyping(_ request: TypingRequest) {
        // If the panel is open it has keyboard focus; close it and give focus back first,
        // then leave a moment for the previous window to become active again.
        let panelWasOpen = closePanel?() ?? false
        var startDelay = Double(startDelaySeconds)
        if panelWasOpen {
            startDelay = max(startDelay, 0.7)
        }

        let options = Typer.Options(
            mode: mode,
            delayMs: Int(delayMs),
            startDelay: startDelay,
            tabsToSpaces: tabsToSpaces,
            returnAtEnd: returnAtEnd,
            powerShellMode: powerShellMode,
            triggerKey: request.triggerShortcut.map { CGKeyCode($0.keyCode) }
        )

        phase = .typing
        current = request
        focusLostTo = nil
        setEscapeHotKey(true)
        isTyping = true
        progress = 0
        statusText = "Typing…"
        cancelHUDHide()
        hud = .progress(0)
        onAppearanceChange?()

        typer.start(text: request.text, options: options, onBegin: { [weak self] in
            self?.watchFocus()
        }, progress: { [weak self] done, total in
            guard let self = self, self.phase == .typing else { return }
            self.progress = Double(done) / Double(max(total, 1))
            self.hud = .progress(self.progress)
            self.onAppearanceChange?()
        }, completion: { [weak self] result in
            self?.finished(result)
        })
    }

    /// The first key is about to be pressed: whatever app is in front now is the one being typed
    /// into. If another app takes over, stop, so the rest does not land in the wrong place.
    private func watchFocus() {
        guard phase == .typing else { return }
        focusGuard.start { [weak self] app in
            guard let self = self, self.phase == .typing, self.focusLostTo == nil else { return }
            self.focusLostTo = app.localizedName ?? "Another app"
            self.typer.cancel()
        }
    }

    private func finished(_ result: Typer.Result) {
        focusGuard.stop()
        let request = current
        current = nil
        phase = .idle
        setEscapeHotKey(false)

        var text = result.cancelled
            ? "stopped after \(result.typed) of \(result.total) characters"
            : "typed \(result.typed) characters"
        let stoppedBy = result.cancelled ? focusLostTo : nil
        if let app = stoppedBy {
            text += " because \(app) came to the front"
        }
        if result.skipped > 0 {
            text += ", skipped \(result.skipped) not on a US keyboard"
            NSSound.beep()
        }
        // A snippet never came from the clipboard, so it never clears it.
        if clearClipboardAfter && (request?.fromClipboard ?? false) && !result.cancelled {
            let unchanged = NSPasteboard.general.changeCount == request?.changeCount
            if shouldClearClipboard(skipped: result.skipped, clipboardUnchanged: unchanged) {
                NSPasteboard.general.clearContents()
                text += ", clipboard cleared"
            } else if result.skipped > 0 {
                // The text did not arrive complete, so it is kept for another try.
                text += ", clipboard kept"
            }
        }
        if let label = request?.label {
            statusText = "\(label): \(text)"
        } else {
            statusText = text.prefix(1).uppercased() + text.dropFirst()
        }
        isTyping = false
        progress = 0
        onAppearanceChange?()

        if let app = stoppedBy {
            flashHUD(.message("Stopped: \(app) came to the front"), seconds: 2.5)
        } else if result.cancelled {
            flashHUD(.message("Stopped"), seconds: 0.9)
        } else if result.skipped > 0 {
            flashHUD(.message("Done · \(result.skipped) skipped"), seconds: 2.5)
        } else {
            flashHUD(.message("Done"), seconds: 0.9)
        }
        refresh()
    }

    // MARK: Snippets

    func newSnippet() {
        onEditSnippet?(Snippet(), true)
    }

    func newSnippetFromClipboard() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        onEditSnippet?(Snippet(text: text), true)
    }

    func editSnippet(_ snippet: Snippet) {
        onEditSnippet?(snippet, false)
    }

    func saveSnippet(_ snippet: Snippet) {
        snippets = upserting(snippet, into: snippets)
    }

    func deleteSnippet(id: UUID) {
        snippets.removeAll { $0.id == id }
    }

    /// Moves a snippet up (-1) or down (+1). The order decides which one gets ⌃⌥1 to ⌃⌥9.
    func moveSnippet(id: UUID, by offset: Int) {
        snippets = movingSnippet(id: id, by: offset, in: snippets)
    }

    /// "Type" next to a snippet in the panel. Like Type Clipboard, it starts right away.
    func typeSnippet(_ snippet: Snippet) {
        switch phase {
        case .typing:
            typer.cancel()
            return
        case .confirming:
            cancelConfirmation()
        case .idle:
            break
        }
        guard checkAccessibility(), let request = snippetRequest(snippet, trigger: nil, triggerShortcut: nil) else {
            return
        }
        startTyping(request)
    }

    // MARK: Snippet backup

    func requestExportSnippets() {
        onExportSnippets?()
    }

    func requestImportSnippets() {
        onImportSnippets?()
    }

    /// Writes all snippets to a backup file. Returns an error message, or nil when it worked.
    func exportSnippets(to url: URL) -> String? {
        guard let data = encodeSnippetBackup(snippets) else {
            return "The snippets could not be prepared for saving."
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return error.localizedDescription
        }
        let noun = snippets.count == 1 ? "snippet" : "snippets"
        statusText = "Exported \(snippets.count) \(noun)"
        return nil
    }

    /// Reads a backup file and merges its snippets in. Returns whether it worked and a message
    /// saying what happened.
    func importSnippets(from url: URL) -> (ok: Bool, message: String) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return (false, error.localizedDescription)
        }
        guard let imported = decodeSnippetBackup(data) else {
            return (false, "This file is not a ClipTyper snippet backup.")
        }
        let merge = mergingSnippets(imported, into: snippets)
        snippets = merge.snippets
        let message = snippetImportSummary(merge)
        statusText = message
        return (true, message)
    }

    // MARK: Warnings before typing

    /// Shows the warnings on screen and waits for a second press of the shortcut.
    /// Nothing is typed unless that press comes; Esc or a few seconds of waiting cancels.
    private func askToConfirm(_ request: TypingRequest, warnings: [String]) {
        phase = .confirming
        pending = request
        setEscapeHotKey(true)
        statusText = "Waiting: " + warnings.joined(separator: "; ")
        cancelHUDHide()
        let keys = shortcutLabel(request.triggerShortcut ?? shortcut)
        hud = .warning(lines: warnings, hint: "\(keys) again to type anyway · esc to cancel")

        let timeout = DispatchWorkItem { [weak self] in
            self?.cancelConfirmation()
        }
        confirmTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
    }

    /// Drops a pending warning without typing. Does nothing if none is showing.
    func cancelConfirmation() {
        guard phase == .confirming else { return }
        endConfirmation()
        statusText = "Cancelled"
        hud = nil
    }

    private func endConfirmation() {
        confirmTimeout?.cancel()
        confirmTimeout = nil
        pending = nil
        phase = .idle
        setEscapeHotKey(false)
    }

    private func capsLockIsOn() -> Bool {
        CGEventSource.flagsState(.hidSystemState).contains(.maskAlphaShift)
    }

    // MARK: HUD

    /// Shows a note on screen for a moment, then hides the HUD.
    private func flashHUD(_ content: HUDContent, seconds: Double) {
        cancelHUDHide()
        hud = content
        let work = DispatchWorkItem { [weak self] in
            self?.hud = nil
        }
        hudHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func cancelHUDHide() {
        hudHide?.cancel()
        hudHide = nil
    }

    // MARK: Shortcut recording (inside the panel)

    func startRecording() {
        if isRecording { return }
        isRecording = true
        recordHint = "F-keys work on their own. Other keys need ⌃, ⌥ or ⌘. Esc cancels."
        // Global shortcuts would catch the keys before the recorder sees them.
        applyHotKeys()
        recordMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleRecording(event)
            return nil
        }
    }

    func stopRecording() {
        if !isRecording { return }
        if let monitor = recordMonitor {
            NSEvent.removeMonitor(monitor)
            recordMonitor = nil
        }
        isRecording = false
        applyHotKeys()
    }

    private func handleRecording(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let code = Int(event.keyCode)

        if code == kVK_Escape && flags.isEmpty {
            stopRecording()
            return
        }

        let isFunctionKey = functionKeyNames[code] != nil
        let hasMainModifier = !flags.intersection([.command, .option, .control]).isEmpty
        if !isFunctionKey && !hasMainModifier {
            NSSound.beep()
            recordHint = "That key needs ⌃, ⌥ or ⌘ held with it. Esc cancels."
            return
        }

        shortcut = Shortcut(keyCode: UInt32(code), modifiers: carbonModifiers(from: flags))
        stopRecording()
    }

    // MARK: Panel data

    /// Refreshes permission state, clipboard size and warnings. Called while the panel is open
    /// and whenever a setting that affects them changes.
    func refresh() {
        let granted = AXIsProcessTrusted()
        if granted != accessibilityGranted {
            accessibilityGranted = granted
        }

        // Reading and scanning the clipboard is only repeated when it, or a setting that
        // changes the result, is different from last time.
        let pasteboard = NSPasteboard.general

        // The status line describes the last attempt ("Clipboard has no text", "Typed 40
        // characters"). Once something new has been copied it no longer applies.
        if phase == .idle && pasteboard.changeCount != statusChangeCount {
            statusChangeCount = pasteboard.changeCount
            if statusText != "Ready" {
                statusText = "Ready"
            }
        }

        let key = "\(pasteboard.changeCount)|\(mode.rawValue)|\(tabsToSpaces)|\(returnAtEnd)"
        if key != analysisKey {
            analysisKey = key
            analysis = analyzeText(pasteboard.string(forType: .string) ?? "", mode: mode,
                                   tabsToSpaces: tabsToSpaces, returnAtEnd: returnAtEnd)
            clipboardCharacters = analysis.characterCount
            clipboardLines = analysis.lineCount
        }

        let warnings = typingWarnings(analysis: analysis, mode: mode,
                                      capsLockOn: capsLockIsOn(), delayMs: Int(delayMs))
        if warnings != clipboardWarnings {
            clipboardWarnings = warnings
        }
    }

    /// Size of the clipboard text. Never the text itself, so a copied password stays off screen.
    var clipboardSummary: String {
        if clipboardCharacters == 0 {
            return "No text on the clipboard"
        }
        let seconds = estimatedSeconds(characters: clipboardCharacters, lines: clipboardLines,
                                       delayMs: Int(delayMs))
        let lineWord = clipboardLines == 1 ? "line" : "lines"
        return "\(clipboardCharacters) characters · \(clipboardLines) \(lineWord) · \(durationLabel(seconds))"
    }

    // MARK: System

    func promptForAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: address) {
            NSWorkspace.shared.open(url)
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            statusText = "Launch at login failed: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
