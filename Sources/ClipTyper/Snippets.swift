import Cocoa
import SwiftUI

// MARK: - Model

/// A saved piece of text that can be typed from the panel.
struct Snippet: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var text: String

    init(id: UUID = UUID(), name: String = "", text: String = "") {
        self.id = id
        self.name = name
        self.text = text
    }
}

/// The name shown in the panel: the snippet's own name, or else its first line of text.
func snippetDisplayName(_ snippet: Snippet) -> String {
    let name = snippet.name.trimmingCharacters(in: .whitespacesAndNewlines)
    if !name.isEmpty {
        return name
    }
    let firstLine = snippet.text
        .split(whereSeparator: { $0.isNewline })
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .first(where: { !$0.isEmpty })
    return firstLine ?? "Untitled"
}

/// The list with the snippet added at the end, or replacing the one with the same id.
func upserting(_ snippet: Snippet, into list: [Snippet]) -> [Snippet] {
    var result = list
    if let index = result.firstIndex(where: { $0.id == snippet.id }) {
        result[index] = snippet
    } else {
        result.append(snippet)
    }
    return result
}

// Snippets are kept in the app's preferences as JSON. They are not encrypted.

func encodeSnippets(_ snippets: [Snippet]) -> Data? {
    try? JSONEncoder().encode(snippets)
}

func decodeSnippets(_ data: Data?) -> [Snippet] {
    guard let data = data, let snippets = try? JSONDecoder().decode([Snippet].self, from: data) else {
        return []
    }
    return snippets
}

// MARK: - Editor

/// What the editor window is working on.
///
/// Deliberately an ObservableObject and not @State: in recent SDKs @State is a macro whose
/// compiler plug-in ships with Xcode but not with the Command Line Tools, and build.sh only
/// needs the Command Line Tools.
final class SnippetDraft: ObservableObject {
    @Published var name: String
    @Published var text: String
    @Published var confirmingDelete = false

    init(_ snippet: Snippet) {
        name = snippet.name
        text = snippet.text
    }
}

/// The contents of the window for adding or changing a snippet.
struct SnippetEditorView: View {
    @ObservedObject var draft: SnippetDraft
    let isNew: Bool
    let mode: TypingMode
    let onSave: (String, String) -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void

    private var canSave: Bool {
        !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Characters that Key presses mode would skip, shown while the text is being edited.
    private var untypeableNote: String? {
        guard mode == .keyCodes else { return nil }
        let found = analyzeText(draft.text, mode: mode, tabsToSpaces: false, returnAtEnd: false)
        guard found.untypeableCount > 0 else { return nil }
        let noun = found.untypeableCount == 1 ? "character" : "characters"
        let sample = found.untypeableSample.map { displayName(for: $0) }.joined(separator: " ")
        let more = found.untypeableDistinctCount > found.untypeableSample.count ? " …" : ""
        return "\(found.untypeableCount) \(noun) can't be typed in Key presses mode: \(sample)\(more)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name (optional)", text: $draft.name)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $draft.text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                )
                .frame(minHeight: 150)

            if let note = untypeableNote {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if !isNew {
                    Button("Delete", role: .destructive) {
                        draft.confirmingDelete = true
                    }
                }
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                // ⌘Return, not Return: Return has to add a line in the text.
                Button("Save") {
                    onSave(draft.name, draft.text)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
                .help("Save (⌘Return)")
            }
        }
        .padding(16)
        .frame(minWidth: 420, minHeight: 300)
        .confirmationDialog("Delete this snippet?", isPresented: $draft.confirmingDelete) {
            Button("Delete", role: .destructive) {
                onDelete()
            }
        }
    }
}

/// Shows the snippet editor in a window of its own. A window stays open while you copy text
/// from somewhere else; the panel closes as soon as you click outside it.
final class SnippetEditorController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    /// Called after the window closes, to hand focus back to the app that had it.
    var onClose: (() -> Void)?

    func open(_ snippet: Snippet, isNew: Bool, model: AppModel) {
        if let window = window {
            // One editor at a time: bring the open one forward instead of losing its changes.
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = SnippetEditorView(
            draft: SnippetDraft(snippet),
            isNew: isNew,
            mode: model.mode,
            onSave: { [weak self, weak model] name, text in
                var saved = snippet
                saved.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                saved.text = text
                model?.saveSnippet(saved)
                self?.close()
            },
            onDelete: { [weak self, weak model] in
                model?.deleteSnippet(id: snippet.id)
                self?.close()
            },
            onCancel: { [weak self] in
                self?.close()
            })

        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = isNew ? "New Snippet" : "Edit Snippet"
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 460, height: 340))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        onClose?()
    }
}
