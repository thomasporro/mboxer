import AppKit

/// Snapshot runs stay behind the user's windows and never take focus.
@MainActor
enum TestRun {
    /// The user's app, to give the focus back to.
    private static var userApp: NSRunningApplication?

    /// Call before the app launches: a prohibited app has no Dock icon, and macOS does not activate it.
    static func prepare() {
        guard Snapshot.dir != nil else { return }
        NSApplication.shared.setActivationPolicy(.prohibited)
        userApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { returnFocus(from: app) }
        }
        // Every window (Settings included) drops below normal windows as soon as it exists.
        NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NSApp.windows.forEach(sendBehind) }
        }
    }

    /// Shows `window` as key and active, behind everything. Only this process believes it is active; the user's app keeps the focus.
    static func show(_ window: NSWindow) {
        if !NSApp.isActive, let event = NSEvent.otherEvent(
            with: .appKitDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil, subtype: NSEvent.EventSubtype.applicationActivated.rawValue, data1: 0, data2: 0
        ) {
            NSApp.sendEvent(event)
        }
        sendBehind(window)
        window.makeKeyAndOrderFront(nil)
    }

    /// Files the app would have selected in Finder: a test run only notes them, because Finder would come to the front.
    private(set) static var shownInFinder: [URL] = []

    static func noteShown(_ urls: [URL]) -> Bool {
        if Snapshot.dir != nil { shownInFinder += urls }
        return Snapshot.dir != nil
    }

    /// Call before a panel or alert opens: AppKit puts it above other apps' windows, so a test run makes it invisible.
    static func hide(_ window: NSWindow) {
        guard Snapshot.dir != nil else { return }
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        guard let panel = window as? NSSavePanel, let answer = panelAnswer else { return }
        panel.directoryURL = answer.folder   // before it opens: later, an open panel ignores it
        if let name = answer.name { panel.nameFieldStringValue = name }
    }

    /// The folder, and the file name if not the suggested one, the next panels open with (ActionChecks).
    static var panelAnswer: (folder: URL, name: String?)?

    private static func returnFocus(from app: NSRunningApplication?) {
        guard app == .current else {
            userApp = app
            return
        }
        Snapshot.log("SNAPSHOT took the focus: FAIL (gave it back)")
        guard let userApp else { return }
        NSApp.yieldActivation(to: userApp)
        userApp.activate()
    }

    private static func sendBehind(_ window: NSWindow) {
        let behind = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        guard window.level != behind, !window.isSheet else { return }
        window.level = behind
        window.ignoresMouseEvents = true
    }
}
