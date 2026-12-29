import AppKit
import ServiceManagement

/// The app that Noctal was before it became part of Swoop.
@MainActor
enum OldApp {
    nonisolated static let bundle = "com.kgarg.insomnia"
    static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first { !$0.isTerminated }
    }
    /// It puts back whatever it changed before it goes. False if it is still there after a while.
    static func quit() async -> Bool {
        running?.terminate()
        for _ in 0..<60 where running != nil { try? await Task.sleep(for: .milliseconds(250)) }
        return running == nil
    }
    private static var watcher: (any NSObjectProtocol)?
    /// Two engines would undo each other, so an old copy that somebody opens is closed again.
    static func watch(_ closed: @escaping @MainActor () -> Void) {
        guard watcher == nil else { return }
        watcher = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == bundle else { return }
            Task { @MainActor in if await quit() { closed() } }
        }
    }

    // MARK: What macOS kept for it

    /// The rest is in the folder that both use.
    static let keys = [
        "weeklyCodexRemaining", "weeklyCodexLimit", "sleepEarlyWhenBothIdle", "waitForBothAgentsAtLimit", "phone.includeTitles", "phone.away",
        "phone.updateDirectory", "NSWindow Frame AIUsageMainWindow", "NSWindow Frame NoctalChats", "NSStatusItem Preferred Position insomnia.status",
    ]
    /// Once, and says if this was the time. Nothing of its own is taken away from it, and what is here already stays.
    static func carryOver(to preferences: UserDefaults, from read: (String) -> Any? = { CFPreferencesCopyAppValue($0 as CFString, bundle as CFString) }) -> Bool {
        let done = "noctal.carriedOver"
        guard !preferences.bool(forKey: done) else { return false }
        preferences.set(true, forKey: done)
        for key in keys where preferences.object(forKey: key) == nil {
            if let value = read(key) { preferences.set(value, forKey: key) }
        }
        return true
    }
    /// It opened at login, so what it does goes on after the next one.
    static func openAtLogin() {
        guard [.notRegistered, .notFound].contains(SMAppService.mainApp.status) else { return }
        do { try SMAppService.mainApp.register() } catch { Log.error("could not open Swoop at login: \(error.localizedDescription)") }
    }
    static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
}
