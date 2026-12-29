import Policy
import XCTest
@testable import NoctalKit

/// What Swoop adds around Noctal's engine: its own words for a rule, the phone's hold on the Mac, and what it took over from the old app.
@MainActor
final class HostTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var later: Date { now.addingTimeInterval(3600) }

    // MARK: Rules

    func testARuleIsShownAsItIs() {
        func seen(_ rule: MacRule) -> NoctalRule { rule.seen(at: now) }
        XCTAssertEqual(seen(MacRule(enabled: true, remaining: nil, requiresIdle: false, leaseEnd: nil, policy: StopPolicy())), NoctalRule())
        let both = StopPolicy(timing: .duration(minutes: 120), codex: .init(remaining: 10, window: 300), claude: .init(remaining: 5, window: 10_080))
        let low = [AwakeRule.Low(.claude, isWeek: true, left: 5), .init(.codex, isWeek: false, left: 10)]
        XCTAssertEqual(seen(MacRule(enabled: false, remaining: nil, requiresIdle: false, leaseEnd: nil, policy: both)), NoctalRule(AwakeRule(low: low), minutes: 120))
        XCTAssertEqual(seen(MacRule(enabled: true, remaining: nil, requiresIdle: false, leaseEnd: later, policy: both)), NoctalRule(AwakeRule(until: later, low: low)))
        // A time that is over says nothing any more.
        XCTAssertEqual(seen(MacRule(enabled: false, remaining: nil, requiresIdle: false, leaseEnd: nil, policy: StopPolicy(timing: .endTime(now)))), NoctalRule())
        // A session from before there were rules.
        let old = seen(MacRule(enabled: true, remaining: 30, requiresIdle: true, leaseEnd: nil, policy: nil))
        XCTAssertEqual(old, NoctalRule(AwakeRule(whenDone: true, low: [.init(.codex, isWeek: true, left: 30)], thenSleep: true)))
        // The usual pause isn't worth a word, another one is.
        XCTAssertNil(seen(MacRule(enabled: false, remaining: nil, requiresIdle: false, leaseEnd: nil, policy: StopPolicy(idleSeconds: NoctalRule.usualQuiet))).quiet)
        XCTAssertEqual(seen(MacRule(enabled: false, remaining: nil, requiresIdle: false, leaseEnd: nil, policy: StopPolicy(idleSeconds: 45))).quiet, 45)
    }

    func testOnlyWhatWasChangedChanges() {
        let policy = StopPolicy(timing: .duration(minutes: 90), codex: .init(remaining: 10, window: 300), idleSeconds: 45)
        let seen = MacRule(enabled: true, remaining: nil, requiresIdle: false, leaseEnd: later, policy: policy).seen(at: now)
        XCTAssertEqual(policy.changed(from: seen, to: seen, at: now), policy)
        var new = seen
        new.ends.thenSleep = true
        // The length and the 45 seconds are still what they were.
        XCTAssertEqual(
            policy.changed(from: seen, to: new, at: now),
            StopPolicy(timing: .duration(minutes: 90), codex: .init(remaining: 10, window: 300), idleSeconds: 45, thenSleep: true))
        new = NoctalRule(AwakeRule(low: [.init(.claude, isWeek: true, left: 20)]), minutes: 60)
        XCTAssertEqual(
            policy.changed(from: seen, to: new, at: now), StopPolicy(timing: .duration(minutes: 60), claude: .init(remaining: 20, window: 10_080)))
        XCTAssertEqual(
            StopPolicy(timing: .endTime(now)).changed(from: NoctalRule(), to: NoctalRule(AwakeRule(whenDone: true)), at: now),
            StopPolicy(idleSeconds: NoctalRule.usualQuiet))
        // Only the pause changes, and it stays within what the engine takes.
        var patient = seen
        patient.quiet = 99_999
        XCTAssertEqual(policy.changed(from: seen, to: patient, at: now).idleSeconds, NoctalRule.quietTimes.upperBound)
        XCTAssertTrue(policy.changed(from: seen, to: patient, at: now).valid)
    }

    func testWhatIsSaidBecomesARule() {
        let rule = AwakeRule(until: later, whenDone: true, low: [.init(.codex, isWeek: false, left: 120)], thenSleep: true)
        let policy = StopPolicy(rule, at: now)
        XCTAssertEqual(policy, StopPolicy(timing: .endTime(later), codex: .init(remaining: 99, window: 300), idleSeconds: NoctalRule.usualQuiet, thenSleep: true))
        XCTAssertTrue(policy.valid)
        XCTAssertTrue(StopPolicy(AwakeRule(), at: now).isIndefinite)
    }

    // MARK: Keeping awake once

    func testKeepingAwakeOnceLeavesTheUsualRuleAlone() async throws {
        let h = Harness()
        defer { h.home.destroy() }
        let manager = h.makeManager()
        let usual = StopPolicy(timing: .duration(minutes: 240))
        let refused = await manager.savePhonePolicy(usual)
        XCTAssertNil(refused)
        let end = h.clock.now.addingTimeInterval(1800)
        let once = await manager.keep(StopPolicy(timing: .endTime(end)))
        XCTAssertTrue(once)
        XCTAssertEqual(manager.session?.stopAt, end)
        XCTAssertTrue(h.guardFake.sleepDisabled)
        XCTAssertEqual(manager.savedPhonePolicy, usual)
        // Another one while it is on takes its place at once.
        let forever = await manager.keep(StopPolicy())
        XCTAssertTrue(forever)
        XCTAssertNil(manager.session?.stopAt)
        XCTAssertEqual(try h.store.loadSession(), manager.session)
        XCTAssertEqual(manager.savedPhonePolicy, usual)
        _ = await manager.end(reason: .user)
        XCTAssertFalse(h.guardFake.sleepDisabled)
        // And the switch still starts with the usual one.
        let started = await manager.startsWithSavedPhonePolicy()
        XCTAssertTrue(started)
        XCTAssertEqual(manager.session?.stopPolicy, usual)
        _ = await manager.end(reason: .user)
    }

    func testATimeThatIsOverIsRefused() async {
        let h = Harness()
        defer { h.home.destroy() }
        let manager = h.makeManager()
        let kept = await manager.keep(StopPolicy(timing: .endTime(h.clock.now.addingTimeInterval(-60))))
        XCTAssertFalse(kept)
        XCTAssertNil(manager.session)
        XCTAssertFalse(h.guardFake.sleepDisabled)
    }

    /// What is left stays the same length after a restart.
    func testASessionLastsAcrossARestart() async throws {
        let h = Harness()
        defer { h.home.destroy() }
        let manager = h.makeManager()
        _ = await manager.keep(StopPolicy(timing: .duration(minutes: 60), codex: .init(remaining: 10, window: 300), thenSleep: true))
        let session = try XCTUnwrap(manager.session)
        XCTAssertEqual(
            NoctalHost.lasting(session),
            StopPolicy(timing: .endTime(h.clock.now.addingTimeInterval(3600)), codex: .init(remaining: 10, window: 300), thenSleep: true))
        _ = await manager.keep(StopPolicy())
        XCTAssertEqual(NoctalHost.lasting(try XCTUnwrap(manager.session)), StopPolicy())
        _ = await manager.end(reason: .user)
    }

    /// After an update the next Swoop goes on with it, and sleep stays off in between.
    func testAnUpdateHandsTheSessionOver() async throws {
        let h = Harness()
        defer { h.home.destroy() }
        let first = h.makeManager()
        let end = h.clock.now.addingTimeInterval(7200)
        _ = await first.keep(StopPolicy(timing: .endTime(end)))
        let handed = await first.handOver()
        XCTAssertTrue(handed)
        XCTAssertTrue(h.guardFake.sleepDisabled)
        h.clock.advance(20)
        let second = h.makeManager()
        await second.reconcile()
        XCTAssertEqual(second.session?.stopAt, end)
        XCTAssertTrue(h.guardFake.sleepDisabled)
        _ = await second.end(reason: .user)
        XCTAssertFalse(h.guardFake.sleepDisabled)
    }

    // MARK: Two who want it awake

    func testSleepComesBackOnceNobodyWantsItOff() async throws {
        let real = FakeSleepGuard(), sleep = SharedSleepGuard(real)
        try await sleep.hold(true)
        XCTAssertTrue(real.sleepDisabled)
        // The engine doesn't take a phone's hold for something that was left behind.
        var seen = try await sleep.isSleepDisabled()
        XCTAssertFalse(seen)
        try await sleep.setSleepDisabled(true)
        seen = try await sleep.isSleepDisabled()
        XCTAssertTrue(seen)
        try await sleep.hold(false)
        XCTAssertTrue(real.sleepDisabled)
        try await sleep.hold(true)
        try await sleep.setSleepDisabled(false)
        XCTAssertTrue(real.sleepDisabled)
        try await sleep.hold(false)
        XCTAssertFalse(real.sleepDisabled)
    }

    func testAPhoneAndASessionTakeTurns() async throws {
        let real = FakeSleepGuard(), sleep = SharedSleepGuard(real), gate = AsyncGate()
        real.sleepGate = gate
        let first = Task { try await sleep.setSleepDisabled(true) }
        while !real.calls.contains("disablesleep 1") { await Task.yield() }
        let second = Task { try await sleep.setSleepDisabled(false) }
        await settleQueuedRequests()
        // The second waits for the first, so the last word is the last one said.
        XCTAssertEqual(real.calls, ["disablesleep 1"])
        await gate.open()
        try await first.value
        try await second.value
        XCTAssertEqual(real.calls, ["disablesleep 1", "disablesleep 0"])
        XCTAssertFalse(real.sleepDisabled)
    }

    func testAFailureIsPassedOnAndTheNextOneStillRuns() async throws {
        let real = FakeSleepGuard(), sleep = SharedSleepGuard(real)
        real.throwOn = ["disablesleep 1"]
        do {
            try await sleep.setSleepDisabled(true)
            XCTFail("it should have said so")
        } catch {}
        real.throwOn = []
        try await sleep.setSleepDisabled(true)
        XCTAssertTrue(real.sleepDisabled)
    }

    // MARK: What it says and keeps

    func testNewsIsOneLine() {
        XCTAssertEqual(HostNotifier.line("Session ended", "Your Mac can sleep again."), "Your Mac can sleep again.")
        XCTAssertEqual(HostNotifier.line("Battery is low", "10% left."), "Battery is low. 10% left.")
    }

    func testTheTrailKeepsAWeek() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("noctal-trail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("trail.json")
        let trail = UsageTrail(file)
        func add(_ hours: Double, _ used: Double, _ plan: AwakeRule.Plan = .claude, minutes: Int = 10_080) {
            let at = now.addingTimeInterval(hours * 3600)
            trail.add([.init(plan, minutes: minutes, used: used, measured: at)], now: at)
        }
        func left(_ hours: Double, _ plan: AwakeRule.Plan = .claude) -> [Double] {
            trail.points(at: now.addingTimeInterval(hours * 3600)).filter { $0.plan == plan }.map(\.left)
        }
        add(0, 10)
        add(0.05, 11) // The same quarter of an hour: only the newest stays.
        add(1, 20)
        add(1, 50, .codex)
        add(1.5, 99, minutes: 300) // The five hours are another limit.
        XCTAssertEqual(left(2), [89, 80])
        XCTAssertEqual(left(2, .codex), [50])
        for hour in 2...6 { add(Double(hour), 30) }
        // Nothing was used from 2 to 6, so its first and its last are enough.
        XCTAssertEqual(left(6), [89, 80, 70, 70])
        add(3, 5) // Older than what is known.
        XCTAssertEqual(left(6), [89, 80, 70, 70])
        XCTAssertEqual(UsageTrail(file).points(at: now.addingTimeInterval(6 * 3600)), trail.points(at: now.addingTimeInterval(6 * 3600)))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(left(169.5), [70, 70])
        XCTAssertEqual(left(170.5), [70])
        XCTAssertEqual(left(200), [])
    }

    func testWebChatsHaveNamesOnly() {
        func chat(_ id: String, _ agent: ChatAgent, _ title: String, _ updated: Double, archived: Bool = false) -> ChatItem {
            ChatItem(id: id, agent: agent, title: title, cwd: "", project: "", updated: updated, archived: archived, indexed: true, messages: 1, turn: "", oneOff: false)
        }
        let all = [
            chat("a", .claude, "Fix the build", 5_000), chat("b", .chatgpt, "Trip to Québec", 2_000), chat("c", .chatgpt, "Old notes", 3_000, archived: true),
        ]
        let lines = NoctalHost.webLines(all, "")
        XCTAssertEqual(lines.map(\.id), ["c", "b"])
        XCTAssertEqual(lines.map(\.isArchived), [true, nil])
        XCTAssertTrue(lines.allSatisfy { $0.web == ChatAgent.chatgpt.name && $0.plan == .codex })
        XCTAssertEqual(NoctalHost.webLines(all, "quebec trip").map(\.id), ["b"])
        XCTAssertTrue(NoctalHost.webLines(all, "build").isEmpty)
    }

    // MARK: From the old app

    func testTheOldAppsSettingsComeAlongOnce() throws {
        let name = scratchSettings()
        let preferences = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { preferences.removePersistentDomain(forName: name) }
        preferences.set("mine", forKey: "NSWindow Frame NoctalChats")
        let old: [String: Any] = ["phone.away": true, "weeklyCodexRemaining": 12, "NSWindow Frame NoctalChats": "theirs", "something else": 1]
        XCTAssertTrue(OldApp.carryOver(to: preferences) { old[$0] })
        XCTAssertTrue(preferences.bool(forKey: "phone.away"))
        XCTAssertEqual(preferences.integer(forKey: "weeklyCodexRemaining"), 12)
        XCTAssertEqual(preferences.string(forKey: "NSWindow Frame NoctalChats"), "mine")
        XCTAssertNil(preferences.object(forKey: "something else"))
        // Not again, or it would undo what the person changed since.
        preferences.set(false, forKey: "phone.away")
        preferences.removeObject(forKey: "weeklyCodexRemaining")
        XCTAssertFalse(OldApp.carryOver(to: preferences) { old[$0] })
        XCTAssertFalse(preferences.bool(forKey: "phone.away"))
        XCTAssertNil(preferences.object(forKey: "weeklyCodexRemaining"))
    }

    // MARK: All of it together

    /// Swoop's window, its voice and the phone all go through this.
    func testWhatSwoopAsksForHappens() async throws {
        let h = Harness(now: Date())
        defer { h.home.destroy() }
        let name = scratchSettings()
        let preferences = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { preferences.removePersistentDomain(forName: name) }
        let manager = h.makeManager()
        let sleep = SharedSleepGuard(h.guardFake)
        let host = NoctalHost(manager, hold: PhoneHold(sleep), paths: h.home.paths, preferences: preferences, hooks: .init(), isPretend: true)
        await host.start()
        XCTAssertFalse(host.state.isOn)

        // A rule for the switch, and then the switch.
        let problem = await host.done(.rule(from: host.state.rule, to: NoctalRule(AwakeRule(whenDone: true), minutes: 60, quiet: 45)))
        XCTAssertNil(problem)
        XCTAssertEqual(manager.savedPhonePolicy, StopPolicy(timing: .duration(minutes: 60), idleSeconds: 45))
        let on = await host.done(.on)
        XCTAssertNil(on)
        XCTAssertTrue(host.state.isOn)
        XCTAssertNotNil(host.rule?.until)
        XCTAssertTrue(h.guardFake.sleepDisabled)

        // One setting, and nothing else with it.
        XCTAssertNil(host.state.setup)
        await host.look()
        let old = try XCTUnwrap(host.state.setup?.settings)
        var new = old
        (new.lowPowerFloor, new.presets, new.freezeList) = (35, [900, 3600], ["com.example.one"])
        let refused = await host.done(.options(from: old, to: new))
        XCTAssertNil(refused)
        XCTAssertEqual(manager.config.lowPowerFloor, 35)
        XCTAssertEqual(manager.config.presets, [900, 3600])
        XCTAssertEqual(manager.config.freezeList, ["com.example.one"])
        XCTAssertEqual(manager.config.endFloor, old.endFloor)
        XCTAssertEqual(try h.store.loadConfig()?.lowPowerFloor, 35)
        XCTAssertEqual(host.state.setup?.settings.lowPowerFloor, 35)

        // An older phone app can still ask Noctal to quit, which only turns it off now.
        let off = await host.done(.quit)
        XCTAssertNil(off)
        XCTAssertFalse(host.state.isOn)
        XCTAssertNil(host.rule)
        XCTAssertFalse(h.guardFake.sleepDisabled)

        // One time only, which isn't what the switch starts with.
        let over = await host.keep(AwakeRule(until: Date().addingTimeInterval(-5)))
        XCTAssertEqual(over, "That time is over already.")
        let once = await host.keep(AwakeRule())
        XCTAssertNil(once)
        XCTAssertEqual(host.rule, AwakeRule())
        XCTAssertEqual(manager.savedPhonePolicy, StopPolicy(timing: .duration(minutes: 60), idleSeconds: 45))

        // It puts everything back before Swoop goes.
        let gone = await host.quit()
        XCTAssertTrue(gone)
        XCTAssertNil(manager.session)
        XCTAssertFalse(h.guardFake.sleepDisabled)
        // And the next one goes on where this one was.
        let next = NoctalHost(h.makeManager(), hold: PhoneHold(sleep), paths: h.home.paths, preferences: preferences, hooks: .init(), isPretend: true)
        await next.start()
        XCTAssertTrue(next.state.isOn)
        XCTAssertEqual(next.rule, AwakeRule())
        _ = await next.allow()
        XCTAssertFalse(h.guardFake.sleepDisabled)
    }
}
