import AppKit

/// Where Noctal remembers what isn't in its folder, and how it reaches macOS. A test copy of Swoop has its own.
@MainActor
enum Kept {
    static var preferences = UserDefaults.standard
    static var tools = PhoneSettings.Tools()
    static var logo = LogoControl()
    /// macOS only keeps these places next to the app's own preferences.
    static var keepsPlaces: Bool { preferences === UserDefaults.standard }
    /// The hotspot that can't be joined because its password isn't here, as after Noctal moved into Swoop:
    /// macOS keeps the old app's password for the old app.
    static func hotspotWithoutPassword(_ config: Config) -> String? {
        let name = config.hotspotSSID.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || tools.hasPassword(name) ? nil : name
    }
}

/// Every window of Noctal's comes to the front this way.
@MainActor
enum Front {
    /// Set by the host, which has the main menu that a window needs.
    static var opens: () -> Void = {}
    static func come() {
        opens()
        NSApp.activate(ignoringOtherApps: true)
    }
    /// It opens where it was the last time.
    static func remember(_ window: NSWindow, as name: String) {
        if Kept.keepsPlaces { window.setFrameAutosaveName(name) }
    }
}
