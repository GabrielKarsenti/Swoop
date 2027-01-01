import Policy
import XCTest
@testable import NoctalKit

/// What the phone asks for besides the switch and its settings: all usage, a chat's cost, the Mac's apps, an export and the logo.
@MainActor
final class HistoryTests: XCTestCase {
    /// Answers in place of `collector.mjs`, when it is told to.
    private final class FakeScript: @unchecked Sendable {
        private let lock = NSLock()
        private var _asked = [[String]](), _answer: Data?, _isSlow = false
        var asked: [[String]] { lock.withLock { _asked } }
        var answer: Data? {
            get { lock.withLock { _answer } }
            set { lock.withLock { _answer = newValue } }
        }
        var isSlow: Bool {
            get { lock.withLock { _isSlow } }
            set { lock.withLock { _isSlow = newValue } }
        }
        func run(_ arguments: [String]) async -> Data? {
            lock.withLock { _asked.append(arguments) }
            while isSlow { try? await Task.sleep(for: .milliseconds(2)) }
            return answer
        }
    }
    private let script = FakeScript()
    private var collector: Collector { Collector { [script] in await script.run($0) } }
    private func report(at: Date, _ day: String = "2026-11-12") throws -> Data {
        var history = UsageHistory()
        (history.at, history.days) = (at, [day])
        return try JSONEncoder().encode(history)
    }

    // MARK: All usage

    func testTwoPhonesShareOneReading() async throws {
        let (collector, now) = (collector, Date())
        script.answer = try report(at: now)
        script.isSlow = true
        async let one = collector.history(now: now)
        async let other = collector.history(now: now)
        while script.asked.isEmpty { await Task.yield() }
        try await Task.sleep(for: .milliseconds(20))
        script.isSlow = false
        let both = await (one, other)
        XCTAssertEqual(both.0, both.1)
        XCTAssertEqual(both.0.days, ["2026-11-12"])
        XCTAssertEqual(script.asked, [["report"]])
        // For a minute it is new enough.
        _ = await collector.history(now: now.addingTimeInterval(59))
        XCTAssertEqual(script.asked.count, 1)
        XCTAssertNil(collector.old(now: now.addingTimeInterval(59)))
        // After that the old one is there at once, and says so, while a new one is read.
        XCTAssertEqual(collector.old(now: now.addingTimeInterval(61))?.isOld, true)
        script.answer = try report(at: now.addingTimeInterval(61), "2026-11-13")
        let new = await collector.history(now: now.addingTimeInterval(61))
        XCTAssertEqual(new.days, ["2026-11-13"])
        XCTAssertNil(new.isOld)
    }

    func testAReadingThatFailedIsntKept() async throws {
        let (collector, now) = (collector, Date())
        script.answer = try report(at: now)
        _ = await collector.history(now: now)
        script.answer = Data(#"{"error":"The disk is full."}"#.utf8)
        let failed = await collector.history(now: now.addingTimeInterval(90))
        XCTAssertEqual(failed.problem, "The disk is full.")
        XCTAssertEqual(collector.old(now: now.addingTimeInterval(90))?.days, ["2026-11-12"])
        XCTAssertNotNil(Collector.history(Data("no JSON".utf8)).problem)
        XCTAssertNotNil(Collector.history(Data()).problem)
        XCTAssertEqual(Collector.history(nil).problem, "Your Mac needs Node.js to read the usage.")
    }

    // MARK: What a chat cost

    private let chat = "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"

    func testACostIsReadAndKept() async {
        let (collector, now) = (collector, Date())
        script.answer = Data(#"{"usage":{"threadUsage":{"nativeUsageUsdMicros":null,"estimatedUsageUsdMicros":3420000,"estimatedUsageCreditsMicros":85500000}}}"#.utf8)
        let cost = await collector.cost(chat, now: now)
        XCTAssertEqual(cost, ChatCost(id: chat, estimated: 3.42, credits: 85.5))
        _ = await collector.cost(chat, now: now.addingTimeInterval(30))
        XCTAssertEqual(script.asked, [["detail", chat]])
        _ = await collector.cost(chat, now: now.addingTimeInterval(61))
        XCTAssertEqual(script.asked.count, 2)
    }

    func testACostThatIsntThereSaysSo() async {
        let collector = collector
        // OpenAI knows the chat and names nothing.
        XCTAssertEqual(Collector.cost(chat, Data(#"{"usage":{"threadUsage":null}}"#.utf8)), ChatCost(id: chat))
        for answer in [nil, Data(), Data(#"{"error":"Signed out"}"#.utf8), Data(#"{"usage":{"error":"Offline"}}"#.utf8)] {
            XCTAssertNotNil(Collector.cost(chat, answer).problem)
        }
        // A failure is asked again right away.
        script.answer = Data(#"{"error":"Signed out"}"#.utf8)
        _ = await collector.cost(chat)
        _ = await collector.cost(chat)
        XCTAssertEqual(script.asked.count, 2)
        // Nothing but an ID gets to the script.
        for wrong in ["", "--help", "../../etc/passwd", "0199a1b2 c3d4 7e5f 8a9b", chat + "\n"] {
            let cost = await collector.cost(wrong)
            XCTAssertNotNil(cost.problem, wrong)
        }
        XCTAssertEqual(script.asked.count, 2)
    }

    func testOnlyAnIDBecomesALink() {
        XCTAssertEqual(ChatLink.codex(chat)?.absoluteString, "codex://threads/" + chat)
        XCTAssertEqual(ChatLink.chatGPT(chat)?.absoluteString, "https://chatgpt.com/c/" + chat)
        XCTAssertEqual(ChatLink.claudeWeb(chat)?.absoluteString, "https://claude.ai/chat/" + chat)
        for wrong in ["", "short", "../../settings", "abcdefgh?q=1", "abcdefgh/ijkl", chat + "\n"] {
            XCTAssertNil(ChatLink.codex(wrong), wrong)
            XCTAssertNil(ChatLink.chatGPT(wrong), wrong)
        }
    }

    // MARK: The Mac's apps

    func testAppsAreFoundByNameAndOnlyOnce() throws {
        let home = TempHome()
        defer { home.destroy() }
        let folder = home.root.appendingPathComponent("apps")
        func app(_ path: String, _ id: String?) throws {
            let contents = folder.appendingPathComponent(path).appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            guard let id else { return }
            let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"], format: .xml, options: 0)
            try info.write(to: contents.appendingPathComponent("Info.plist"))
        }
        try app("Zebra.app", "test.zebra")
        try app("Tools/anvil.app", "test.anvil")
        try app("Tools/Deeper/Hidden.app", "test.hidden")
        try app("Zebra copy.app", "test.zebra")
        try app("Broken.app", nil)
        try app("Mate.app", "test.mate.helper")
        try app("Zebra.app/Contents/Inside.app", "test.inside")
        let found = InstalledApps.all(in: [folder, folder.appendingPathComponent("not there")])
        XCTAssertEqual(found.map { $0.id }, ["test.anvil", "test.zebra"])
        XCTAssertEqual(found.first?.name, "anvil")
        // And on this Mac there are some.
        XCTAssertTrue(InstalledApps.all().contains { $0.id == "com.apple.Safari" })
    }

    // MARK: An export in parts

    private func parts(_ data: Data, _ length: Int, id: UUID = UUID(), isZip: Bool = false) -> [ExportPart] {
        stride(from: 0, to: data.count, by: length).map {
            ExportPart(id: id, plan: .claude, isZip: isZip, start: $0, size: data.count, data: data.subdata(in: $0..<min(data.count, $0 + length)))
        }
    }
    private func inside(_ home: TempHome) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: home.root.path))?.filter { $0.hasPrefix("swoop-export-") } ?? [] }

    func testAnExportIsPutTogetherReadAndGone() async throws {
        let home = TempHome()
        defer { home.destroy() }
        let whole = Data((0..<2500).map { UInt8($0 % 251) })
        var seen = [(data: Data?, name: String, plan: AwakeRule.Plan, access: Int?)]()
        let box = ExportBox(in: home.root) { file, plan in
            let access = (try? FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path))?[.posixPermissions] as? Int
            seen.append((try? Data(contentsOf: file), file.lastPathComponent, plan, access))
            return (7, nil)
        }
        let all = parts(whole, 1000, isZip: true)
        var answers = [ExportState]()
        for part in all { answers.append(await box.take(part)) }
        XCTAssertEqual(answers.map(\.got), [1000, 2000, 2500])
        XCTAssertEqual(answers.map(\.chats), [nil, nil, 7])
        XCTAssertTrue(answers.allSatisfy { $0.problem == nil && $0.id == all[0].id })
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.data, whole)
        XCTAssertEqual(seen.first?.name, "export.zip")
        XCTAssertEqual(seen.first?.plan, .claude)
        XCTAssertEqual(seen.first?.access, 0o700)
        XCTAssertEqual(inside(home), [])
    }

    func testAnExportOutOfOrderIsRefused() async throws {
        let home = TempHome()
        defer { home.destroy() }
        var reads = 0
        let box = ExportBox(in: home.root) { _, _ in
            reads += 1
            return (1, nil)
        }
        let all = parts(Data(repeating: 1, count: 30), 10)
        // The middle of a file nobody began.
        var answer = await box.take(all[1])
        XCTAssertNotNil(answer.problem)
        // A part left out, and after that nothing of it is there any more.
        _ = await box.take(all[0])
        XCTAssertEqual(inside(home).count, 1)
        answer = await box.take(all[2])
        XCTAssertNotNil(answer.problem)
        XCTAssertEqual(inside(home), [])
        // More than it said, nothing at all, and too much.
        let id = UUID()
        for (size, count) in [(5, 10), (5, 0), (0, 0), (ExportPart.limit + 1, 10)] {
            answer = await box.take(ExportPart(id: id, plan: .codex, isZip: true, start: 0, size: size, data: Data(count: count)))
            XCTAssertNotNil(answer.problem, "\(size) \(count)")
            XCTAssertEqual(inside(home), [])
        }
        XCTAssertEqual(reads, 0)
        // A new one takes the place of one that wasn't finished.
        _ = await box.take(all[0])
        for part in parts(Data(repeating: 2, count: 30), 10) { answer = await box.take(part) }
        XCTAssertEqual(answer.chats, 1)
        // The phone went away in the middle.
        _ = await box.take(all[0])
        box.drop()
        XCTAssertEqual(inside(home), [])
    }

    func testAnExportThatIsBeingReadStaysUntilItIsDone() async throws {
        let home = TempHome()
        defer { home.destroy() }
        var goOn: CheckedContinuation<Void, Never>?
        let box = ExportBox(in: home.root) { _, _ in
            await withCheckedContinuation { goOn = $0 }
            return (nil, "There are no chats in it.")
        }
        let part = parts(Data(repeating: 1, count: 10), 10)[0]
        async let answer = box.take(part)
        while goOn == nil { await Task.yield() }
        box.drop()
        XCTAssertEqual(inside(home).count, 1)
        let second = await box.take(parts(Data(repeating: 1, count: 10), 10)[0])
        XCTAssertNotNil(second.problem)
        XCTAssertEqual(inside(home).count, 1)
        goOn?.resume()
        let end = await answer
        XCTAssertEqual(end.problem, "There are no chats in it.")
        XCTAssertNil(end.chats)
        XCTAssertEqual(inside(home), [])
    }

    func testWhatTheScriptSaysAboutAnExportGetsThrough() async {
        let (collector, file) = (collector, URL(fileURLWithPath: "/tmp/export.zip"))
        script.answer = Data(#"{"count":12,"chatgpt":{"chats":[]}}"#.utf8)
        var answer = await collector.take(file, .codex)
        XCTAssertEqual(answer.chats, 12)
        script.answer = Data(#"{"error":"This isn’t an export."}"#.utf8)
        answer = await collector.take(file, .claude)
        XCTAssertEqual(answer.problem, "This isn’t an export.")
        script.answer = Data()
        answer = await collector.take(file, .claude)
        XCTAssertNotNil(answer.problem)
        XCTAssertEqual(script.asked.map { $0[0] }, ["import-chatgpt", "import-claude", "import-claude"])
    }

    // MARK: The logo

    func testThePhoneSetsTheLogo() async throws {
        let h = Harness(now: Date())
        defer { h.home.destroy() }
        let name = scratchSettings()
        let preferences = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { preferences.removePersistentDomain(forName: name) }
        let before = Kept.logo
        defer { Kept.logo = before }
        let light = FakeLogoLight(display: FakeDisplayDimmer())
        Kept.logo = LogoControl(light)
        let host = NoctalHost(h.makeManager(), hold: PhoneHold(SharedSleepGuard(h.guardFake)), paths: h.home.paths, preferences: preferences, hooks: .init(), isPretend: true)
        await host.start()
        await host.look()
        XCTAssertEqual(host.state.logo?.follows, true)
        for (asked, got) in [(25, 25), (140, 100), (-3, 0)] {
            let problem = await host.done(.logo(asked))
            XCTAssertNil(problem)
            XCTAssertEqual(host.state.logo?.percent, got)
            XCTAssertEqual(host.state.logo?.follows, false)
            XCTAssertEqual(light.tables.fixedNits.map(LogoScale.percent), got)
        }
        let problem = await host.done(.logo(nil))
        XCTAssertNil(problem)
        XCTAssertEqual(host.state.logo?.follows, true)
        XCTAssertEqual(light.tables, .automatic)
        // A Mac whose logo has no light says so, and shows nothing to set.
        light.isMissing = true
        Kept.logo = LogoControl(light)
        await host.look()
        XCTAssertNil(host.state.logo)
        let none = await host.done(.logo(50))
        XCTAssertNotNil(none)
    }
}
