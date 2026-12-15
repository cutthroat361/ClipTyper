// Temporary checks for the 1.3.0 branch, run on GitHub's Macs. Removed before merging.
import Cocoa
import SwiftUI
import Carbon.HIToolbox

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "PASS  \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

func spin(seconds: Double, until done: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end && !done() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
}

func activate(_ name: String) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    task.arguments = ["-a", name]
    try? task.run()
    task.waitUntilExit()
}

func frontName() -> String {
    NSWorkspace.shared.frontmostApplication?.localizedName ?? "nil"
}

@MainActor func png(_ view: some View, width: CGFloat, name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: width))
    hosting.appearance = NSAppearance(named: .aqua)
    let size = hosting.fittingSize
    hosting.frame = NSRect(origin: .zero, size: size)
    hosting.layoutSubtreeIfNeeded()
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
        print("FAIL  could not render \(name)"); failures += 1; return
    }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    let data = rep.representation(using: .png, properties: [:])!
    print("IMAGE \(name) \(Int(size.width))x\(Int(size.height))")
    print("BEGIN-PNG \(name)")
    print(data.base64EncodedString())
    print("END-PNG \(name)")
}

@MainActor func run() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    // ---- Model: snippet shortcuts ----
    let model = AppModel()
    model.enabled = true
    model.shortcut = Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey))
    model.snippetsEnabled = true
    let names = ["Restart spooler", "Get services", "Flush DNS", "IP config", "Check disk",
                 "Who am I", "Uptime", "Event log", "GP update", "Tenth one"]
    model.snippets = names.enumerated().map { Snippet(name: $1, text: "echo \($0 + 1)") }
    let labels = model.snippetShortcutLabels
    check(labels.count == 9, "nine snippets get shortcuts (got \(labels.count))")
    check(labels[model.snippets[0].id] == "⌃⌥1", "first snippet is ⌃⌥1 (\(labels[model.snippets[0].id] ?? "none"))")
    check(labels[model.snippets[8].id] == "⌃⌥9", "ninth snippet is ⌃⌥9")
    check(labels[model.snippets[9].id] == nil, "tenth snippet has no shortcut")

    let tenth = model.snippets[9].id
    model.moveSnippet(id: tenth, by: -1)
    check(model.snippets[8].id == tenth, "Move Up puts the tenth snippet ninth")
    check(model.snippetShortcutLabels[tenth] == "⌃⌥9", "and it now has ⌃⌥9")
    model.moveSnippet(id: tenth, by: 1)
    check(model.snippetShortcutLabels[tenth] == nil, "Move Down takes the shortcut away again")

    model.shortcut = Shortcut(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(controlKey | optionKey))
    check(model.snippetShortcutLabels[model.snippets[0].id] == nil
          && model.snippetShortcutLabels.count == 8,
          "main shortcut set to ⌃⌥1 wins over the first snippet")
    model.shortcut = Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey))
    check(model.snippetShortcutLabels.count == 9, "back to nine after the main shortcut moves away")

    model.snippetsEnabled = false
    check(model.snippetShortcutLabels.isEmpty, "snippets off: no snippet shortcuts")
    model.snippetsEnabled = true
    model.enabled = false
    check(model.snippetShortcutLabels.isEmpty, "shortcut switch off: no snippet shortcuts")
    model.enabled = true
    check(model.snippetShortcutLabels.count == 9, "both back on: nine shortcuts")

    // Can someone else register ⌃⌥1 now? It must be taken by ClipTyper.
    let other = HotKeyCenter()
    let stolen = other.register(id: 7, shortcut: snippetShortcut(at: 0)!) {}
    check(!stolen, "⌃⌥1 is really registered with the system")
    other.unregister(id: 7)

    // ---- Model: export and import ----
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cliptyper-preview-\(getpid())")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("ClipTyper Snippets.json")
    check(model.exportSnippets(to: file) == nil, "export writes a file")
    if let text = try? String(contentsOf: file, encoding: .utf8) {
        print("---- exported file (first lines) ----")
        print(text.split(separator: "\n").prefix(12).joined(separator: "\n"))
        print("----")
    }
    let saved = model.snippets
    model.snippets = [saved[0]]
    let first = model.importSnippets(from: file)
    check(first.ok && first.message == "Imported 10 snippets: 9 new, 1 already here", "import: \(first.message)")
    check(model.snippets == saved, "import restores the same list in the same order")
    let again = model.importSnippets(from: file)
    check(again.message == "Imported 10 snippets: 10 already here", "import twice: \(again.message)")
    let junk = dir.appendingPathComponent("junk.json")
    try? Data("{\"name\": \"package\"}".utf8).write(to: junk)
    let bad = model.importSnippets(from: junk)
    check(!bad.ok && model.snippets == saved, "unrelated JSON is refused and changes nothing: \(bad.message)")

    // ---- Panel picture ----
    model.snippets = Array(saved.prefix(3)) + [Snippet(name: "", text: "Get-Process | Sort-Object CPU -Descending")]
    spin(seconds: 0.3)
    png(PanelView(model: model), width: 350, name: "panel")

    // ---- Typer: onBegin ----
    let typer = Typer()
    var events: [String] = []
    let quiet = Typer.Options(mode: .unicode, delayMs: 1, startDelay: 0, tabsToSpaces: true,
                              returnAtEnd: false, powerShellMode: false, triggerKey: nil)
    var done = false
    typer.start(text: "", options: quiet, onBegin: { events.append("begin") },
                progress: { _, _ in }, completion: { _ in events.append("done"); done = true })
    spin(seconds: 5) { done }
    check(events == ["begin", "done"], "onBegin comes before completion: \(events)")

    events = []
    done = false
    var slow = quiet
    slow.startDelay = 2
    typer.start(text: "abc", options: slow, onBegin: { events.append("begin") },
                progress: { _, _ in }, completion: { result in
                    events.append(result.cancelled ? "cancelled" : "done"); done = true })
    spin(seconds: 0.3)
    typer.cancel()
    spin(seconds: 5) { done }
    check(events == ["cancelled"], "stopped during the start delay: no onBegin \(events)")

    // ---- FocusGuard ----
    activate("Finder")
    spin(seconds: 3) { frontName() == "Finder" }
    print("front before: \(frontName())")
    let focusGuard = FocusGuard()
    var changedTo: String?
    focusGuard.start { changedTo = $0.localizedName ?? "?" }
    activate("Finder")
    spin(seconds: 1.5)
    check(changedTo == nil, "the same app coming forward again is not a change")
    activate("TextEdit")
    spin(seconds: 10) { changedTo != nil }
    print("front after: \(frontName())")
    check(changedTo == "TextEdit", "another app coming to the front is noticed (\(changedTo ?? "nothing"))")
    focusGuard.stop()
    changedTo = nil
    activate("Finder")
    spin(seconds: 2)
    check(changedTo == nil, "nothing is reported after stop()")

    // ---- FocusGuard stops a run, wired like AppModel does it ----
    activate("Finder")
    spin(seconds: 3) { frontName() == "Finder" }
    events = []
    done = false
    var lostTo: String?
    var outcome: Typer.Result?
    var long = quiet
    long.delayMs = 30
    let typer2 = Typer()
    typer2.start(text: String(repeating: "x", count: 400), options: long, onBegin: {
        focusGuard.start { app in
            lostTo = app.localizedName
            typer2.cancel()
        }
    }, progress: { _, _ in }, completion: { result in
        focusGuard.stop()
        outcome = result
        done = true
    })
    spin(seconds: 1)
    activate("TextEdit")
    spin(seconds: 15) { done }
    if let r = outcome {
        print("run: typed \(r.typed) of \(r.total), cancelled \(r.cancelled), lost to \(lostTo ?? "-")")
        check(r.cancelled && r.typed < r.total && lostTo == "TextEdit",
              "typing stops when TextEdit comes to the front")
    } else {
        check(false, "the run finished")
    }
}

MainActor.assumeIsolated { run() }
print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
exit(failures == 0 ? 0 : 1)
