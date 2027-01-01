import AppKit
import CoreGraphics
import Observation
import Policy
import SwiftUI

/// Noctal, run by Swoop: the engine that keeps the Mac awake, the moon in the menu bar and Noctal's own windows.
/// This is all that Swoop sees of it.
@MainActor
public final class NoctalHost {
    /// What Swoop does for it.
    public struct Hooks {
        /// Something the person should hear about.
        public var say: @MainActor (String) -> Void = { _ in }
        /// Just before one of its windows shows.
        public var opens: @MainActor () -> Void = {}
        /// What the person's accounts say about their plans, from the last so many seconds if there is such an answer already.
        public var limits: @MainActor (TimeInterval) async -> [(limit: PlanLimit, at: Date)] = { _ in [] }
        /// A phone may show how much was used while nobody looked.
        public var isFollowed: @MainActor () -> Bool = { false }
        public init() {}
    }
    public typealias Window = NoctalWindow

    /// How things are. Without what only `done` knows, such as why something didn't work.
    public private(set) var state = NoctalState()
    /// What ends the session that is on. Its time is a clock time.
    public private(set) var rule: AwakeRule?
    /// Something in `state` or `rule` is different.
    public var onChange: @MainActor () -> Void = {}

    let manager: SessionManager
    let preferences: UserDefaults
    let hold: PhoneHold
    let trail: UsageTrail
    let places: Paths
    private let status: any StatusSource
    private let hooks: Hooks
    private let isPretend: Bool
    private var moon: StatusItemController?
    private lazy var settings = SettingsWindow { [manager] in AnyView(SettingsView(manager: manager)) }
    private var isStarted = false
    /// Why it isn't ready yet.
    private var delay = "Noctal is still starting. Try again in a moment."
    /// Somebody puts the Mac to sleep right after this ends.
    private var isGoing = false
    private var looked = (machine: Date.distantPast, setup: Date.distantPast)
    private var trailTimer: Timer?

    public convenience init(_ preferences: UserDefaults, hooks: Hooks) {
        let sleep = SharedSleepGuard(PmsetSleepGuard())
        let paths = Paths.fromEnvironment()
        let manager = SessionManager.live(paths: paths, sleepGuard: sleep, notifier: HostNotifier(hooks.say))
        self.init(manager, hold: PhoneHold(sleep), paths: paths, preferences: preferences, hooks: hooks)
    }
    init(_ manager: SessionManager, hold: PhoneHold, paths: Paths, preferences: UserDefaults, hooks: Hooks, isPretend: Bool = false) {
        (self.manager, self.hold, self.preferences, self.hooks, self.isPretend) = (manager, hold, preferences, hooks, isPretend)
        places = paths
        Kept.preferences = preferences
        trail = UsageTrail(paths.appSupport.appendingPathComponent("usage-trail.json"))
        status = manager.services.map(LiveStatusSource.init) ?? PlaceholderStatus()
        state.isOpen = true
        Front.opens = hooks.opens
        LiveUsage.shared.collect = { pause in Self.windows(await hooks.limits(pause)) }
        manager.askAccounts = { report in
            LiveUsage.shared.refresh(after: 300)
            LiveUsage.shared.apply(to: &report)
        }
        if !isPretend {
            manager.inUse = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 60 }
        }
        manager.onRest = { [weak self] in
            guard let self, !isGoing else { return }
            Task { await self.settle() }
        }
    }

    // MARK: Starting

    /// Goes on with what was on before. The app that Noctal used to be is quit first, because two engines would undo each other.
    public func start() async {
        var left: StopPolicy?
        if !isPretend {
            left = await retire()
            if OldApp.carryOver(to: preferences), manager.config.launchAtLogin { OldApp.openAtLogin() }
            OldApp.watch { [weak self] in self?.hooks.say("Noctal is part of Swoop now, so I closed the old app.") }
            renewBackstop()
        }
        syncLogin()
        moon = StatusItemController(manager: manager, status: status) { [weak self] in self?.show(.settings) }
        UsageDashboard.shared.attach(manager) { [weak self] in self?.show(.controls) }
        await manager.reconcile()
        isStarted = true
        await resume(left)
        Task { [manager] in await MacLink.shared.connect(to: manager) }
        follow()
        let timer = Timer(timeInterval: 900, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.record() } }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        trailTimer = timer
        record()
    }
    /// What the old app was keeping the Mac awake for, if it was.
    private func retire() async -> StopPolicy? {
        guard OldApp.running != nil else { return nil }
        let left = (try? manager.store.loadSession()).flatMap { $0 }
        while !(await OldApp.quit()) {
            delay = "The old Noctal app is still open, so Swoop can’t take over yet. Quit it from its own moon."
            hooks.say(delay)
            try? await Task.sleep(for: .seconds(60))
        }
        guard let left, !left.isExpired(at: Date()) else { return nil }
        return Self.lasting(left)
    }
    /// The rule of a session with a clock time instead of a length, so what is left of it stays the same.
    static func lasting(_ session: Session) -> StopPolicy {
        var policy = session.stopPolicy ?? MacRule(
            enabled: true, remaining: session.codexLimit.map { 100 - $0 }, requiresIdle: session.waitsForAgents, leaseEnd: nil, policy: nil).selectedPolicy
        if let end = session.stopAt ?? (session.renewsLease ? nil : session.endsAt) { policy.timing = .endTime(end) }
        return policy
    }
    /// The script that gives sleep back when Swoop can't. macOS runs it, so it is outside the app.
    private func renewBackstop() {
        guard let new = Assets.file("backstop.sh").flatMap({ try? Data(contentsOf: $0) }) else { return Log.error("backstop.sh is missing from the app") }
        let file = places.backstopScript
        guard (try? Data(contentsOf: file)) != new || !FileManager.default.isExecutableFile(atPath: file.path) else { return }
        do {
            try new.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        } catch { Log.error("could not install backstop.sh: \(error.localizedDescription)") }
    }

    // MARK: Ending

    private static let resumeKey = "noctal.resume"
    /// It was on when Swoop quit. Its time may have come since.
    private func resume(_ left: StopPolicy?) async {
        let kept = preferences.data(forKey: Self.resumeKey).flatMap { try? JSONDecoder().decode(StopPolicy.self, from: $0) }
        preferences.removeObject(forKey: Self.resumeKey)
        guard manager.session == nil, let policy = left ?? kept, policy.valid else { return }
        if case .endTime(let end) = policy.timing, end <= Date() { return }
        if !(await manager.keep(policy)) { Log.error("could not go on with the last session: \(manager.lastError ?? "no reason")") }
    }
    private func keepForLater() {
        guard let session = manager.session, let data = try? JSONEncoder().encode(Self.lasting(session)) else { return }
        preferences.set(data, forKey: Self.resumeKey)
    }
    /// The person quits Swoop. Everything is put back first. False if that didn't work yet, so Swoop has to stay to try again.
    public func quit() async -> Bool {
        keepForLater()
        await hold.set(false)
        let outcome = await manager.end(reason: .quit)
        switch outcome {
        case .restored, .incomplete(agentArmed: true):
            UsageDashboard.shared.shutdown()
            return true
        case .locked, .incomplete(agentArmed: false), .sessionRetained, .journalUnreadable:
            Log.error("quit deferred: recovery still pending (\(outcome)); staying to retry")
            preferences.removeObject(forKey: Self.resumeKey)
            return false
        }
    }
    /// Another Swoop opens in a moment, as after an update, and goes on with what is on.
    public func handOver() async {
        if manager.session != nil, !(await manager.handOver()) {
            keepForLater()
            _ = await manager.end(reason: .quit)
        }
        UsageDashboard.shared.shutdown()
    }

    // MARK: What it says

    var isFollowed: Bool { hooks.isFollowed() }
    private var controls: PhoneControls { PhoneControls(manager: manager, defaults: preferences) }
    var phoneSettings: PhoneSettings {
        PhoneSettings(manager: manager) { .init(titles: MacLink.shared.titles, away: MacLink.shared.away) } share: { new in
            let link = MacLink.shared
            if new.titles != link.titles { link.includeTitles(new.titles) }
            if new.away != link.away { link.reachAway(new.away) }
        }
    }

    private func read() -> (NoctalState, AwakeRule?) {
        var new = state
        let now = Date(), session = manager.session
        new.isOn = session != nil
        new.rule = controls.rule.seen(at: now)
        new.setup?.settings = Self.recoded(phoneSettings.settings()) ?? NoctalOptions()
        new.throttled = status.throttledBrowsers
        let logo = Kept.logo
        new.logo = logo.percent.map { NoctalLogo(percent: $0, follows: logo.isAutomatic, heldBackAt: logo.heldBackAt, problem: logo.problem) }
        var ends = new.rule.ends
        ends.until = session?.stopAt
        return (new, session == nil ? nil : ends)
    }
    /// Says when something changed, whoever changed it.
    private func follow() {
        let (new, ends) = withObservationTracking { read() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        show(new, ends)
    }
    private func show(_ new: NoctalState, _ ends: AwakeRule?) {
        guard new != state || ends != rule else { return }
        (state, rule) = (new, ends)
        onChange()
    }
    /// Who changed something sees it at once.
    private func showNow() {
        let (new, ends) = read()
        show(new, ends)
    }

    /// Reads what nobody tells it about: the battery, the browsers and the apps that would pause.
    /// To be called every few seconds, and only while somebody looks.
    public func look() async {
        guard isStarted else { return }
        let now = Date()
        status.refreshInstant()
        if now.timeIntervalSince(looked.machine) > 20 {
            looked.machine = now
            status.refreshOnDemand()
        }
        // Wattwind and the room change it too.
        await Kept.logo.refresh()
        var setup = state.setup
        if now.timeIntervalSince(looked.setup) > 20 || setup == nil {
            looked.setup = now
            syncLogin()
            setup = seen(await phoneSettings.answer(SettingsRequest()))
        }
        // Read after the wait, because something may have changed meanwhile.
        var (new, ends) = read()
        new.setup = setup
        new.setup?.settings = Self.recoded(phoneSettings.settings()) ?? NoctalOptions()
        new.lines = moon?.menuItems().filter { $0.kind == .info || $0.kind == .warning }.map(\.title)
        show(new, ends)
    }
    private func seen(_ reply: SettingsReply) -> NoctalSetup? {
        var setup: NoctalSetup? = Self.recoded(reply)
        setup?.lacksPassword = Kept.hotspotWithoutPassword(manager.config) != nil
        return setup
    }
    /// The two sides give the same settings the same names.
    static func recoded<New: Decodable>(_ old: some Encodable) -> New? {
        (try? JSONEncoder().encode(old)).flatMap { try? JSONDecoder().decode(New.self, from: $0) }
    }
    /// macOS has the last word on what opens at login, and Swoop's own settings change it too.
    private func syncLogin() {
        guard !isPretend else { return }
        let isOn = OldApp.opensAtLogin
        if manager.config.launchAtLogin != isOn {
            manager.config.launchAtLogin = isOn
            try? manager.store.saveConfig(manager.config)
        }
    }

    // MARK: Changing

    /// Does what the person wants, and says why if it didn't work.
    public func done(_ wish: NoctalWish) async -> String? {
        guard await isReady() else { return delay }
        let problem = await make(wish)
        // What only the settings themselves know, such as the names of new apps, is read again soon.
        looked.setup = .distantPast
        showNow()
        return problem
    }
    /// Right after Swoop opened, a wish waits a little for the engine.
    private func isReady() async -> Bool {
        for _ in 0..<100 where !isStarted { try? await Task.sleep(for: .milliseconds(200)) }
        return isStarted
    }
    private func make(_ wish: NoctalWish) async -> String? {
        let now = Date()
        switch wish {
        case .open: return nil
        case .on:
            guard manager.session == nil else { return nil }
            // It doesn't start with a time that is over.
            let policy = controls.rule.selectedPolicy.current(at: now)
            if policy != manager.savedPhonePolicy, let no = await manager.savePhonePolicy(policy) { return no.message }
            return await manager.startsWithSavedPhonePolicy() ? nil : manager.lastError ?? "Noctal couldn’t turn on. Try again."
        // A phone app from before 4.4 can still ask Noctal to quit. It is a part of Swoop now, so it only turns off.
        case .off, .quit: return await allow()
        case .rule(let old, let new):
            let policy = controls.rule.selectedPolicy.changed(from: old, to: new, at: now)
            return await manager.savePhonePolicy(policy)?.message
        case .options(let old, let new):
            guard let old: MacSettings = Self.recoded(old), let new: MacSettings = Self.recoded(new) else { return "Swoop couldn’t read these settings." }
            return await edit(.init(old: old, new: new))
        case .hotspot(let name, let password):
            let old = phoneSettings.settings()
            var new = old
            new.hotspotName = name
            return await edit(.init(old: old, new: new, hotspotPassword: password))
        case .relaunch(let name):
            guard status.throttledBrowsers.contains(name) else { return nil }
            status.relaunchUnthrottled(name)
            looked.machine = .distantPast
            return nil
        case .logo(let percent):
            let logo = Kept.logo
            guard logo.percent != nil else { return "This Mac’s Apple logo has no light." }
            if let percent { await logo.set(min(100, max(0, percent))) } else { await logo.followScreen() }
            return logo.problem
        }
    }
    private func edit(_ edit: SettingsRequest.Edit) async -> String? {
        syncLogin()
        let reply = await phoneSettings.answer(SettingsRequest(edit: edit))
        state.setup = seen(reply)
        return reply.problem
    }

    /// Keeps the Mac awake by this rule from now on. The one that the switch starts with stays as it is.
    public func keep(_ rule: AwakeRule) async -> String? {
        guard await isReady() else { return delay }
        defer { showNow() }
        let now = Date()
        if let until = rule.until, until <= now { return "That time is over already." }
        return await manager.keep(StopPolicy(rule, at: now)) ? nil : manager.lastError ?? "Noctal couldn’t turn on. Try again."
    }
    /// Lets it sleep again, and says why if that didn't work.
    public func allow() async -> String? {
        guard manager.session != nil || manager.pendingEnd != nil else { return nil }
        defer { showNow() }
        switch await manager.end(reason: .user) {
        case .restored, .incomplete(agentArmed: true): return nil
        default: return manager.lastError ?? "Your Mac can’t sleep normally yet. Noctal goes on trying."
        }
    }
    /// The same, and nothing else keeps it awake either, for somebody who puts the Mac to sleep right after.
    public func release() async -> String? {
        isGoing = true
        defer { isGoing = false }
        await hold.set(false)
        return await allow()
    }
    /// While a phone uses the Mac, which may have woken it.
    public func hold(_ on: Bool) async {
        let was = hold.isOn
        await hold.set(on)
        if was, !on { await settle() }
    }
    /// A Mac with its lid closed would be asleep if nothing had kept it awake.
    private func settle() async {
        guard !isPretend, !hold.isOn, manager.session == nil, LidObserver.readClamshellState() == true, !Self.hasOtherDisplay else { return }
        await manager.sleepIfOff()
    }
    private static var hasOtherDisplay: Bool {
        var screens = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &screens, &count) == .success else { return false }
        return screens.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    // MARK: Its windows

    public func show(_ window: Window) {
        switch window {
        case .settings:
            syncLogin()
            settings.show()
        case .usage: UsageDashboard.shared.showDashboard()
        case .chats: ChatsWindow.shared.show()
        case .phone: MacLink.shared.show()
        case .controls: moon?.toggleDropdown()
        }
    }
}

/// What the engine has to tell the person, in Swoop's own words and place.
final class HostNotifier: Notifying {
    private let say: @MainActor (String) -> Void
    init(_ say: @escaping @MainActor (String) -> Void) { self.say = say }
    /// Titles that say nothing the text doesn't.
    static let plain = ["Session ended", "Session restored", "Sleep restored", "Network recovered", "5 minutes left"]
    static func line(_ title: String, _ body: String) -> String { plain.contains(title) ? body : "\(title). \(body)" }
    func post(title: String, body: String) {
        Log.info("notify: \(title) - \(body)")
        let (say, line) = (say, Self.line(title, body))
        Task { @MainActor in say(line) }
    }
}
