import XCTest
@testable import NoctalKit

/// The Apple logo stays lit at its own level while the lid is closed and the screen is dark.
@MainActor
final class LogoLightTests: XCTestCase {
    private var h: Harness!
    /// The app keeps it; the lid's actions only know it weakly.
    private var manager: SessionManager!

    override func setUp() async throws { h = Harness() }
    override func tearDown() async throws {
        manager = nil
        h.home.destroy()
    }

    private func make(keepsScreenOn: Bool = true, sampler: BrightnessSampler? = nil) async -> (SessionManager, LidActions) {
        let manager = h.makeManager()
        manager.config.keepDisplayAwake = keepsScreenOn
        manager.config.darkenDisplayOnLidClose = false
        manager.config.muteOnLidClose = false
        manager.config.freezeAllApps = false
        manager.config.freezeList = []
        self.manager = manager
        await manager.start(duration: 3600)
        XCTAssertTrue(manager.isActive)
        let freezer = FakeFreezer(apps: [], processes: [], control: h.procs)
        return (manager, LidActions(manager: manager, freezer: freezer, docker: DockerRule(freezer: freezer, probe: { false }), audio: h.audio,
                                    display: h.display, keyboard: h.keyboard, logo: h.logo, sampler: sampler))
    }
    /// macOS turns it off by itself.
    private func closeLid() {
        h.clamshell.closed = true
        h.logo.lidClosed = true
    }
    private func openLid() {
        h.clamshell.closed = false
        h.logo.lidClosed = false
    }

    // MARK: The level

    func testEveryPercentComesBackTheSame() {
        for percent in 0...100 { XCTAssertEqual(LogoScale.percent(LogoScale.nits(percent)), percent) }
        XCTAssertEqual(LogoScale.nits(0), 0)
        XCTAssertEqual(LogoScale.nits(100), 1000)
        XCTAssertEqual(LogoScale.nits(140), 1000)
    }

    func testOneLevelIsToldFromApplesOwnAlsoIn32Bits() {
        XCTAssertNil(LogoTables.automatic.fixedNits)
        let nits = LogoScale.nits(25)
        func short(_ rows: [[Double]]) -> [[Double]] { rows.map { $0.map { Double(Float($0)) } } }
        let back = LogoTables(level: short(LogoTables.fixed(nits).level), least: short(LogoTables.fixed(nits).least), most: short(LogoTables.fixed(nits).most))
        XCTAssertTrue(back.matches(.fixed(nits)))
        XCTAssertEqual(back.fixedNits.map(LogoScale.percent), 25)
        XCTAssertFalse(back.matches(.fixed(LogoScale.nits(26))))
        XCTAssertFalse(back.matches(.automatic))
        // A level with Apple's limits for the room isn't one level.
        var half = LogoTables.fixed(nits)
        half.most = LogoTables.automatic.most
        XCTAssertNil(half.fixedNits)
    }

    func testTheSliderShowsWhatTheOtherAppChose() async {
        let control = LogoControl(h.logo)
        await control.refresh()
        XCTAssertTrue(control.isAutomatic)
        h.logo.tables = .fixed(LogoScale.nits(25))
        await control.refresh()
        XCTAssertEqual(control.percent, 25)
        XCTAssertFalse(control.isAutomatic)
        await control.set(60)
        XCTAssertEqual(h.logo.tables.fixedNits.map(LogoScale.percent), 60)
        await control.followScreen()
        XCTAssertEqual(h.logo.tables, .automatic)
        XCTAssertTrue(control.isAutomatic)
        h.logo.refuses = true
        await control.set(10)
        XCTAssertNotNil(control.problem)
        XCTAssertTrue(control.isAutomatic)
    }

    func testItSaysWhenMacOSHoldsTheLevelBack() async {
        let control = LogoControl(h.logo)
        // It looks once by itself, which would count as one of the two below.
        while control.percent == nil { await Task.yield() }
        h.logo.limit = LogoScale.nits(78)
        await control.set(100)
        await control.refresh()
        XCTAssertNil(control.heldBackAt, "it may still be on its way")
        await control.refresh()
        XCTAssertEqual(control.heldBackAt, 78)
        XCTAssertEqual(control.percent, 100)
        h.logo.limit = 1000
        await control.refresh()
        XCTAssertNil(control.heldBackAt)
    }

    /// macOS works out the limits for the room only now and then, and holds the level to the last ones until then.
    func testANewLevelCountsUnderTheLimitsOfTheOneBefore() {
        func row(_ rows: [[Double]], _ at: Double) -> Double { rows.last { $0[0] <= at }![1] }
        for before in [0, 10, 100] {
            let old = LogoTables.fixed(LogoScale.nits(before))
            for room in [0.0, 1, 54, 5000] {
                let (least, most) = (row(old.least, room), row(old.most, room))
                for percent in [0, 1, 25, 80, 100] {
                    let level = row(LogoTables.fixed(LogoScale.nits(percent)).level, 600)
                    XCTAssertEqual(LogoScale.percent(min(most, max(least, level))), percent, "from \(before)% at \(room) lux")
                }
            }
        }
    }

    func testALevelFromTheFirstVersionGetsOpenLimitsOnce() async {
        let nits = LogoScale.nits(25), flat = LogoTables.fixed(nits).level
        h.logo.tables = LogoTables(level: flat, least: flat, most: flat)
        XCTAssertEqual(h.logo.tables.fixedNits.map(LogoScale.percent), 25)
        let control = LogoControl(h.logo)
        for _ in 0..<3 { await control.refresh() }
        XCTAssertEqual(h.logo.writes, [.fixed(nits)])
        XCTAssertEqual(control.percent, 25)
        XCTAssertFalse(control.isAutomatic)
    }

    func testAMacWithoutALitLogoShowsNothing() async {
        h.logo.isMissing = true
        let control = LogoControl(h.logo)
        await control.refresh()
        XCTAssertNil(control.percent)
    }

    // MARK: The lid

    func testAChosenLevelStaysWithTheLidClosed() async throws {
        for percent in [25, 100] {
            let (manager, actions) = await make()
            h.logo.tables = .fixed(LogoScale.nits(percent))
            closeLid()
            await actions.onClose()
            XCTAssertEqual(h.display.brightness, 0)
            XCTAssertEqual(h.logo.read()?.isLit, true)
            XCTAssertEqual(h.logo.tables.fixedNits.map(LogoScale.percent), percent)
            openLid()
            await actions.onOpen()
            XCTAssertEqual(h.display.brightness, 0.7)
            XCTAssertEqual(h.logo.tables.fixedNits.map(LogoScale.percent), percent)
            XCTAssertNil(try h.store.loadState()?.heldLogo)
            await manager.end(reason: .user)
        }
    }

    func testWithoutAChosenLevelItKeepsTheLastOneAndThenFollowsTheScreenAgain() async throws {
        let sampler = BrightnessSampler(display: h.display, keyboard: h.keyboard, logo: h.logo, idleSeconds: { 0 })
        let (_, actions) = await make(sampler: sampler)
        sampler.sample()
        // The closing lid covers the light sensor first.
        h.display.brightness = 0.1
        closeLid()
        await actions.onClose()
        XCTAssertEqual(h.logo.tables.fixedNits ?? 0, 70, accuracy: 0.01)
        XCTAssertEqual(h.logo.read()?.isLit, true)
        openLid()
        await actions.onOpen()
        XCTAssertEqual(h.logo.tables, .automatic)
        XCTAssertNil(try h.store.loadState()?.heldLogo)
    }

    func testItIsWrittenDownBeforeAnythingChanges() async throws {
        let (_, actions) = await make()
        let store = h.store, written = Locked<[Bool]>([])
        h.logo.onChange = { written.value.append((try? store.loadState())?.heldLogo?.tables == .automatic) }
        closeLid()
        await actions.onClose()
        XCTAssertFalse(written.value.isEmpty)
        XCTAssertTrue(written.value.allSatisfy { $0 })
    }

    func testTheKeyboardUnderTheLidStaysDark() async throws {
        let (_, actions) = await make()
        closeLid()
        await actions.onClose()
        XCTAssertEqual(h.keyboard.brightness, 0)
        openLid()
        await actions.onOpen()
        XCTAssertEqual(h.keyboard.brightness, 0.5)
    }

    func testWithoutTheScreenKeptOnTheLogoIsLeftAlone() async throws {
        let (manager, actions) = await make(keepsScreenOn: false)
        closeLid()
        actions.bridgeLogo()
        await actions.onClose()
        XCTAssertTrue(h.logo.lidClosed)
        XCTAssertTrue(h.logo.writes.isEmpty)
        XCTAssertNil(manager.state.heldLogo)
    }

    func testALogoThatIsOffStaysOff() async throws {
        let (manager, actions) = await make()
        h.logo.tables = .fixed(0)
        closeLid()
        actions.bridgeLogo()
        await actions.onClose()
        XCTAssertEqual(h.logo.read()?.isLit, false)
        XCTAssertNil(manager.state.heldLogo)
        XCTAssertTrue(h.keyboard.sets.isEmpty)
    }

    func testItComesBackOnIfMacOSTurnsItOffAgain() async throws {
        let (_, actions) = await make()
        closeLid()
        actions.bridgeLogo()
        XCTAssertFalse(h.logo.lidClosed)
        await actions.onClose()
        h.logo.lidClosed = true
        await actions.maintainClosedDisplay { true }
        XCTAssertEqual(h.logo.read()?.isLit, true)
        XCTAssertEqual(h.display.brightness, 0)
    }

    func testALevelChosenWithTheLidClosedStays() async throws {
        let (_, actions) = await make()
        closeLid()
        await actions.onClose()
        XCTAssertNotNil(manager.state.heldLogo)
        h.logo.tables = .fixed(LogoScale.nits(40))
        await actions.maintainClosedDisplay { true }
        openLid()
        await actions.onOpen()
        XCTAssertEqual(h.logo.tables.fixedNits.map(LogoScale.percent), 40)
        XCTAssertNil(try h.store.loadState()?.heldLogo)
    }

    func testFollowingTheScreenChosenWithTheLidClosedStays() async throws {
        let (_, actions) = await make()
        h.logo.tables = .fixed(LogoScale.nits(40))
        closeLid()
        await actions.onClose()
        h.logo.tables = .automatic
        await actions.maintainClosedDisplay { true }
        XCTAssertEqual(h.logo.read()?.isLit, true)
        openLid()
        await actions.onOpen()
        XCTAssertEqual(h.logo.tables, .automatic)
    }

    func testTheEndWithTheLidClosedTellsMacOSTheTruth() async throws {
        let (manager, actions) = await make()
        closeLid()
        await actions.onClose()
        XCTAssertFalse(h.logo.lidClosed)
        await manager.end(reason: .user)
        XCTAssertTrue(h.logo.lidClosed)
        XCTAssertEqual(h.logo.tables, .automatic)
        XCTAssertNil(try h.store.loadState()?.heldLogo)
    }

    func testAfterACrashTheNextStartGivesItBack() async throws {
        let (_, actions) = await make()
        closeLid()
        await actions.onClose()
        XCTAssertNotNil(h.logo.tables.fixedNits)
        openLid()
        let next = h.makeManager()
        await next.restoreAll()
        XCTAssertEqual(h.logo.tables, .automatic)
        XCTAssertNil(try h.store.loadState()?.heldLogo)
    }

    func testARefusalIsKeptForLater() async throws {
        let (manager, actions) = await make()
        closeLid()
        await actions.onClose()
        h.logo.refuses = true
        openLid()
        await actions.onOpen()
        XCTAssertNotNil(try h.store.loadState()?.heldLogo)
        XCTAssertNotNil(manager.lastError)
        h.logo.refuses = false
        await actions.onOpen()
        XCTAssertNil(try h.store.loadState()?.heldLogo)
        XCTAssertEqual(h.logo.tables, .automatic)
    }
}
