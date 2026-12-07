// Temporary: draws the new panel and the snippet editor on a CI Mac.
import Cocoa
import SwiftUI

let outDir = CommandLine.arguments[1]
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

func snapshot(_ view: NSView, _ name: String) {
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        print("snapshot \(name): FAILED")
        return
    }
    view.cacheDisplay(in: view.bounds, to: rep)
    let data = rep.representation(using: .png, properties: [:])
    try? data?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    print("snapshot \(name): \(Int(view.bounds.width))x\(Int(view.bounds.height))")
}

func renderPanel(_ model: AppModel, _ name: String) {
    let root = PanelView(model: model).background(Color(white: 0.16))
    let hosting = NSHostingView(rootView: root)
    hosting.appearance = NSAppearance(named: .darkAqua)
    let size = hosting.fittingSize
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = hosting
    window.orderFrontRegardless()
    snapshot(hosting, name)
    window.orderOut(nil)
}

func capture(_ name: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-x", "\(outDir)/\(name).png"]
    try? process.run()
    process.waitUntilExit()
    print("captured \(name): exit \(process.terminationStatus)")
}

var model: AppModel!
let editor = SnippetEditorController()

DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    MainActor.assumeIsolated {
        model = AppModel()
        model.powerShellMode = true
        model.snippetsEnabled = true
        model.snippets = []
        model.saveSnippet(Snippet(name: "Restart print spooler", text: "Restart-Service spooler -Force"))
        model.saveSnippet(Snippet(name: "", text: "ipconfig /flushdns\nipconfig /registerdns"))
        var third = Snippet(name: "Check disk space on all drives of the server", text: "Get-PSDrive -PSProvider FileSystem")
        model.saveSnippet(third)
        third.text = "Get-PSDrive -PSProvider FileSystem | Format-Table -AutoSize"
        model.saveSnippet(third)
        print("snippets: \(model.snippets.count) names: \(model.snippets.map { snippetDisplayName($0) })")
        let stored = decodeSnippets(UserDefaults.standard.data(forKey: "snippets"))
        print("stored in defaults: \(stored.count), same as model: \(stored == model.snippets)")
        renderPanel(model, "panel-snippets")

        let saved = model.snippets
        model.snippets = []
        renderPanel(model, "panel-empty")
        model.snippetsEnabled = false
        renderPanel(model, "panel-off")
        model.snippetsEnabled = true
        model.snippets = saved
        for n in 4...7 {
            model.saveSnippet(Snippet(name: "Extra snippet \(n)", text: "echo \(n)"))
        }
        renderPanel(model, "panel-many")
        model.snippets = saved
        let screen = NSScreen.main ?? NSScreen.screens.first
        print("screen visible height: \(screen?.visibleFrame.height ?? -1)")

        // Does a ScrollView capped with frame(maxHeight:) shrink to short content?
        let short = ScrollView(.vertical) { Text("short").padding(20) }
            .frame(width: 350).frame(maxHeight: 634)
        let long = ScrollView(.vertical) { VStack { ForEach(0..<60) { Text("row \($0)") } } }
            .frame(width: 350).frame(maxHeight: 634)
        print("probe short fitting: \(NSHostingView(rootView: short).fittingSize)")
        print("probe long fitting: \(NSHostingView(rootView: long).fittingSize)")
        for (name, view) in [("short", AnyView(short)), ("long", AnyView(long))] {
            let controller = NSHostingController(rootView: view)
            controller.sizingOptions = [.preferredContentSize]
            controller.view.layoutSubtreeIfNeeded()
            print("probe \(name) preferredContentSize: \(controller.preferredContentSize)")
        }

        let demo = Snippet(name: "Restart print spooler",
                           text: "Stop-Service spooler -Force\nRemove-Item C:\\Windows\\System32\\spool\\PRINTERS\\* -Force\nStart-Service spooler\n# готово")
        editor.open(demo, isNew: false, model: model)
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
    MainActor.assumeIsolated {
        print("key window: \(NSApp.keyWindow?.title ?? "none")")
        capture("editor")
        editor.close()
        print("after close, key window: \(NSApp.keyWindow?.title ?? "none")")
        exit(0)
    }
}
app.run()
