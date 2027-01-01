#if LAB
    import Foundation
    import Policy

    /// Noctal for a test copy of Swoop. Rules, settings and windows are the real ones, but what the engine would change
    /// about the Mac is only written down.
    extension NoctalHost {
        public static func pretend(in folder: URL, _ preferences: UserDefaults, hooks: Hooks, note: @escaping @Sendable (String) -> Void) -> NoctalHost {
            let root = folder.appendingPathComponent("noctal", isDirectory: true), paths = Paths(root: root)
            // Its own log too.
            setenv(Paths.environmentKey, root.path, 1)
            let sleep = SharedSleepGuard(PretendSleep(root.appendingPathComponent("pretend-never-sleeps"), note: note)), control = PretendControl(note: note), notifier = HostNotifier(hooks.say)
            let manager = SessionManager(paths: paths, sleepGuard: sleep, processControl: control, backstop: PretendBackstop(), notifier: notifier, clamshell: { false })
            manager.services = AppServices(
                paths: paths, notifier: notifier, audio: NoopAudioControl(), processControl: control, keychain: PretendKeychain(),
                locationPermission: LocationPermission(authorizationStatus: .notDetermined) { note("Mac: ask for Location") })
            Kept.tools.openAtLogin = { note("Mac: open at login \($0)") }
            let saved = PretendPasswords()
            Kept.tools.savePassword = { network, _ in
                saved.add(network)
                note("Mac: save the password of \(network)")
            }
            Kept.tools.hasPassword = { saved.has($0) }
            Kept.logo = LogoControl(PretendLogo(note: note))
            // The old phone app's way in stays on this Wi-Fi.
            preferences.set(false, forKey: "phone.away")
            return NoctalHost(manager, hold: PhoneHold(sleep), paths: paths, preferences: preferences, hooks: hooks, isPretend: true)
        }
    }

    extension NoctalHost {
        /// What the page and the window show for the Apple logo.
        public static var logo: (percent: Int?, isAutomatic: Bool) { (Kept.logo.percent, Kept.logo.isAutomatic) }
    }

    private final class PretendLogo: LogoLighting, @unchecked Sendable {
        private let note: @Sendable (String) -> Void
        private let lock = NSLock()
        private var tables = LogoTables.automatic
        init(note: @escaping @Sendable (String) -> Void) { self.note = note }
        func read() -> LogoReading? { lock.withLock { LogoReading(tables: tables, nits: tables.fixedNits ?? 79, isLit: true) } }
        func write(_ new: LogoTables) -> Bool {
            lock.withLock { tables = new }
            note("Mac: Apple logo " + (new.fixedNits.map { "\(LogoScale.percent($0))%" } ?? "follows the screen"))
            return true
        }
        func say(lidClosed: Bool) { note("Mac: lid closed \(lidClosed) for the Apple logo") }
    }

    private final class PretendSleep: SleepGuarding, @unchecked Sendable {
        private let note: @Sendable (String) -> Void
        private let lock = NSLock()
        private var saves = false
        /// Like macOS, it still knows after Swoop is gone.
        private let never: URL
        init(_ never: URL, note: @escaping @Sendable (String) -> Void) { (self.never, self.note) = (never, note) }
        func setSleepDisabled(_ disabled: Bool) async throws {
            if disabled { try Data().write(to: never) } else { try? FileManager.default.removeItem(at: never) }
            note("Mac: disablesleep \(disabled)")
        }
        func isSleepDisabled() async throws -> Bool { FileManager.default.fileExists(atPath: never.path) }
        func setLowPowerMode(_ on: Bool) async throws {
            lock.withLock { saves = on }
            note("Mac: lowpowermode \(on)")
        }
        func isLowPowerModeOn() async throws -> Bool { lock.withLock { saves } }
    }
    private struct PretendControl: ProcessSignaling {
        let note: @Sendable (String) -> Void
        func suspend(_ processes: [FrozenProcess], expectedParents: [Int32: Int32]) -> SuspendReport {
            note("Mac: pause \(processes.count) processes")
            return SuspendReport(suspended: processes.map(\.pid))
        }
        func resume(_ processes: [FrozenProcess]) -> ResumeReport {
            note("Mac: resume \(processes.count) processes")
            var report = ResumeReport()
            report.resumed = processes.map(\.pid)
            return report
        }
    }
    private struct PretendBackstop: BackstopScheduling { func arm() async throws {} }
    /// Only the names of the networks.
    private final class PretendPasswords: @unchecked Sendable {
        private let lock = NSLock()
        private var names = Set<String>()
        func add(_ name: String) { lock.withLock { _ = names.insert(name) } }
        func has(_ name: String) -> Bool { lock.withLock { names.contains(name) } }
    }
    private struct PretendKeychain: KeychainStoring {
        func get(service: String, account: String) throws -> String? { nil }
        func set(service: String, account: String, value: String) throws {}
        func delete(service: String, account: String) throws {}
    }
#endif
