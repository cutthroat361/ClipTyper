import Cocoa

/// Watches which app is in front while ClipTyper types.
///
/// Key presses always go to the app in front. If another app takes over halfway, because you
/// clicked it or a chat window popped up, the rest of the text would land there (and in a chat
/// box a line break can send it). So the owner stops typing as soon as this reports a change.
///
/// It works per app: switching between two windows or tabs of the same app is not noticed.
final class FocusGuard: NSObject {
    private var targetPID: pid_t?
    private var onChange: ((NSRunningApplication) -> Void)?

    /// Starts watching, with the app in front right now as the one being typed into.
    /// `onChange` is called on the main thread with the app that took over.
    func start(onChange: @escaping (NSRunningApplication) -> Void) {
        stop()
        targetPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        self.onChange = onChange
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil)
    }

    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(
            self, name: NSWorkspace.didActivateApplicationNotification, object: nil)
        targetPID = nil
        onChange = nil
    }

    @objc private func appActivated(_ notification: Notification) {
        guard let target = targetPID,
              let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != target else { return }
        onChange?(app)
    }
}
