#if LAB
  import AppKit
  import NoctalKit
  import Policy
  import WebKit

  /// `Tools/lab/moon` uses the moon of a test copy, its menu, Noctal's windows and Swoop's own page the way a person
  /// would, and checks what that did. It writes `lab/moon.txt`, with what it saw in `lab/moon`.
  @MainActor
  final class MoonCheck {
    private let app: AppDelegate
    private let out = Lab.folder.appendingPathComponent("moon.txt")
    private let seen = Lab.folder.appendingPathComponent("moon", isDirectory: true)
    private var (lines, wrong) = ([String](), 0)
    private var unseen = Set<String>()
    private static let pageArrow: CGFloat = 233
    private static let settings = "Noctal Settings", page = "Keep Awake", phone = "Noctal for iPhone", chats = "Noctal · Chats"

    init(_ app: AppDelegate) { self.app = app }
    private var noctal: Noctal { app.noctal }
    private var rule: NoctalRule { noctal.state.rule }
    private var options: NoctalOptions { noctal.state.setup?.settings ?? NoctalOptions() }
    /// The engine of a test copy only writes down what it would do to the Mac.
    private var heard: [String] {
      let text = (try? String(contentsOf: Lab.folder.appendingPathComponent("heard.txt"), encoding: .utf8)) ?? ""
      return text.split(separator: "\n").map(String.init)
    }
    private var sleepless: Bool? { heard.last { $0.contains("disablesleep") }.map { $0.hasSuffix("true") } }

    /// All parts, or the one that is named.
    func run(_ only: String?) async {
      // Accessibility leaves out a window on another Space, and someone may switch while this runs.
      let everywhere = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { told in
        MainActor.assumeIsolated {
          guard let window = told.object as? NSWindow, window.styleMask.contains(.titled), !window.collectionBehavior.contains(.canJoinAllSpaces) else { return }
          window.collectionBehavior = window.collectionBehavior.subtracting([.moveToActiveSpace, .fullScreenPrimary]).union([.canJoinAllSpaces, .fullScreenAuxiliary])
        }
      }
      defer { NotificationCenter.default.removeObserver(everywhere) }
      try? FileManager.default.createDirectory(at: seen, withIntermediateDirectories: true)
      let parts: [(String, () async -> Void)] = [
        ("bar", bar), ("panel", panel), ("menu", menu), ("settings", settings), ("phone", phone), ("chats", chats), ("usage", usage), ("page", page),
        ("swoop", swoop), ("options", startOptions),
      ]
      guard await wait(20, { self.noctal.state.setup != nil }), Mirror.moon() != nil else { return note("FAILED: Noctal didn’t start") }
      // The menu bar takes a moment to show a new icon. Nobody clicks before that.
      await wait(10) { Mirror.moon()?.window?.occlusionState.contains(.visible) == true }
      await nap(1)
      switch only {
      case "again": await again()
      case "adopt": await adopt()
      default:
        for (name, part) in parts where only == nil || only == name {
          note("— \(name)")
          await part()
          closeAll()
        }
      }
      note(wrong == 0 ? "PASSED" : "FAILED: \(wrong)")
      if only != "again" { await quit(on: only == nil || only == "quit") }
    }

    // MARK: Telling

    private func note(_ text: String) {
      lines.append(text)
      try? (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8)
    }
    private func check(_ name: String, _ ok: Bool, _ why: String = "") {
      if !ok { wrong += 1 }
      note((ok ? "ok     " : "WRONG  ") + name + (ok || why.isEmpty ? "" : ": " + why))
    }
    private func save(_ name: String, _ window: String? = nil) {
      try? Mirror.dump(window).write(to: seen.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
    }
    private func shoot(_ name: String, _ title: String) async {
      if let window = window(title) { await Mirror.shoot(window.windowNumber, seen.appendingPathComponent(name + ".png")) }
    }

    // MARK: Using

    private func nap(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    @discardableResult
    private func wait(_ seconds: Double = 4, _ test: () -> Bool) async -> Bool {
      let end = Date().addingTimeInterval(seconds)
      while Date() < end {
        if test() { return true }
        await nap(0.08)
      }
      return test()
    }
    private func window(_ title: String) -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title.hasPrefix(title) } }
    private func closeAll() {
      for title in [Self.settings, Self.page, Self.phone, Self.chats, "Noctal · Usage"] { window(title)?.close() }
    }
    private func find(_ role: String, _ label: String, in window: String? = nil, after: String? = nil) -> Mirror.Thing? {
      var all = Mirror.things(in: window)
      if let window, all.isEmpty, let mine = self.window(window), unseen.insert(window).inserted {
        note("note   “\(window)” is open, but Accessibility doesn’t have it. On this Space: \(mine.isOnActiveSpace), active: \(NSApp.isActive)")
      }
      if let after { all = Array(all.drop { $0.label != after }.dropFirst()) }
      let roles = role == "menu" ? ["AXPopUpButton", "AXMenuButton"] : [role]
      let fits = all.filter { roles.contains($0.role) }
      return label.isEmpty ? fits.first : fits.first { $0.label == label } ?? fits.first { $0.label.hasPrefix(label) }
    }
    /// A field goes by the words before it or in it.
    private func field(_ label: String, in window: String) -> Mirror.Thing? {
      find("AXTextField", label, in: window) ?? find("AXTextField", "", in: window, after: label)
    }
    /// The order in the lists of apps doesn’t matter.
    private func same(_ one: NoctalOptions, _ other: NoctalOptions) -> Bool {
      func tidy(_ options: NoctalOptions) -> NoctalOptions {
        var options = options
        options.freezeList.sort()
        options.agentList.sort()
        return options
      }
      return tidy(one) == tidy(other)
    }
    /// Swoop's page only has what shows, so this scrolls until the thing is there.
    private func show(_ role: String, _ label: String, in window: String?, after: String? = nil) async {
      guard window == Self.page, let page = self.window(Self.page) else { return }
      for part in [nil, 0, 0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1] as [CGFloat?] {
        if let part { Mirror.scroll(page, to: part); await nap(0.3) }
        if find(role, label, in: window, after: after) != nil { return }
      }
    }
    @discardableResult
    private func press(_ label: String, role: String = "AXButton", in window: String? = nil, after: String? = nil) async -> Bool {
      var found: Mirror.Thing?
      await show(role, label, in: window, after: after)
      guard await wait(3, { found = self.find(role, label, in: window, after: after); return found != nil }), let found else { return false }
      Mirror.act(found)
      return true
    }
    /// Opens a group, or closes it.
    private func fold(_ label: String, in window: String, after: String? = nil) async {
      await show("AXDisclosureTriangle", label, in: window, after: after)
      // The click goes to the key window, which this one isn’t while someone works in another app.
      if let mine = self.window(window), NSApp.keyWindow != mine {
        note("note   key window before the click: \(NSApp.keyWindow?.title ?? "none"), active: \(NSApp.isActive)")
        NSApp.activate(ignoringOtherApps: true)
        mine.makeKeyAndOrderFront(nil)
        _ = await wait(3) { NSApp.keyWindow == mine }
      }
      if let one = find("AXDisclosureTriangle", label, in: window, after: after) { await Mirror.click(one, window == Self.page ? Self.pageArrow : 34) }
      await nap(0.6)
    }
    /// Presses a switch twice and looks at what that changed.
    private func flip(_ label: String, in window: String? = nil, _ value: @escaping () -> Bool) async {
      let before = value()
      guard await press(label, role: "AXCheckBox", in: window) else { return check(label, false, "it isn’t there") }
      let (went, came) = (await wait { value() != before }, await press(label, role: "AXCheckBox", in: window))
      check(label, await wait { value() == before } && went && came, went ? "it doesn’t change back" : "it changes nothing")
    }
    /// The light of the Apple logo. A test copy only pretends to have one.
    private func logo(in window: String) async {
      await flip("Follow the screen and the room", in: window) { NoctalHost.logo.isAutomatic }
      let before = NoctalHost.logo.percent ?? 0
      guard let slider = find("AXSlider", "Apple logo brightness", in: window) else { return check("Apple logo brightness", false, "it isn’t there") }
      Mirror.act(slider, kAXIncrementAction)
      let went = await wait { (NoctalHost.logo.percent ?? 0) > before && !NoctalHost.logo.isAutomatic }
      check("Apple logo brightness goes up and stays", went, "\(before) became \(NoctalHost.logo.percent ?? 0)")
      await press("Follow the screen and the room", role: "AXCheckBox", in: window)
      check("It follows the screen again", await wait { NoctalHost.logo.isAutomatic } && heard.contains { $0.contains("Apple logo follows the screen") })
    }
    private func step(_ label: String, by size: Int, in window: String? = nil, _ value: @escaping () -> Int?) async {
      let before = value() ?? 0
      guard let one = find("AXIncrementor", label, in: window) else { return check(label, false, "it isn’t there") }
      Mirror.act(one, kAXIncrementAction)
      let went = await wait { value() == before + size }
      if let one = find("AXIncrementor", label, in: window) { Mirror.act(one, kAXDecrementAction) }
      check(label + " ±\(size)", await wait { value() == before } && went, "\(before) became \(value().map(String.init) ?? "nothing")")
    }
    /// Opens a menu and picks from it.
    @discardableResult
    private func pick(_ item: String, from label: String, in window: String? = nil, after: String? = nil) async -> Bool {
      guard await press(label, role: "menu", in: window, after: after) else { return false }
      return await choose(item, in: window)
    }
    /// Opens a menu, looks for this in it and closes it again.
    private func offers(_ item: String, from label: String, in window: String? = nil, after: String? = nil) async -> Bool {
      guard await press(label, role: "menu", in: window, after: after) else { return false }
      let found = await wait(3) { self.find("AXMenuItem", item, in: window) != nil }
      Mirror.dismissMenus()
      await nap(0.4)
      return found
    }
    private func choose(_ item: String, in window: String? = nil) async -> Bool {
      var one: Mirror.Thing?
      guard await wait(3, { one = self.find("AXMenuItem", item, in: window); return one != nil }), let one else {
        Mirror.dismissMenus()
        await nap(0.4)
        return false
      }
      Mirror.act(one)
      await nap(0.35)
      return true
    }

    // MARK: The menu bar

    private func showPanel(_ shown: Bool = true) async -> Bool {
      func isOpen() -> Bool { find("AXCheckBox", "Keep your Mac awake") != nil }
      if isOpen() != shown, let moon = Mirror.moon() { Mirror.click(moon) }
      return await wait { isOpen() == shown }
    }
    private func shootBar(_ name: String) async {
      guard let screen = NSScreen.screens.first?.frame, let place = Mirror.moon()?.window?.frame else { return }
      await Mirror.shoot(CGRect(x: place.minX - 160, y: screen.height - place.maxY, width: 360, height: place.height), seen.appendingPathComponent(name + ".png"))
    }
    private func bar() async {
      func holds(_ view: NSView?) -> Bool { view.map { $0.className.contains("StatusHostingView") || $0.subviews.contains(where: holds) } ?? false }
      let moons = NSApp.windows.filter { holds($0.contentView) }, own = app.item.button?.window
      check("There is one moon", moons.count == 1, "\(moons.count)")
      check("Swoop’s own icon is next to it", own?.isVisible == true && own !== moons.first && own?.frame.minX != moons.first?.frame.minX)
      await shootBar("bar-off")
      noctal.tell(.on)
      check("On: the engine keeps the Mac awake", await wait { self.noctal.state.isOn && self.sleepless == true })
      await nap(1.5)
      await shootBar("bar-on")
      noctal.tell(.off)
      check("Off: the Mac may sleep again", await wait { !self.noctal.state.isOn && self.sleepless == false })
    }
    private func panel() async {
      let start = rule
      check("A click opens the panel", await showPanel())
      // The frame has about 11 points of shadow and arrow above the panel itself.
      let moon = Mirror.moon()?.window?.frame, hung = NSApp.windows.first { $0.isVisible && $0.className == "_NSPopoverWindow" }?.frame
      let over = moon.flatMap { moon in hung.map { Int($0.maxY - moon.minY) } }
      check("It hangs below the menu bar", over.map { abs($0) < 20 } ?? false, over.map { "\($0) points above its lower edge" } ?? "no panel")
      save("panel")
      await flip("Keep your Mac awake") { self.noctal.state.isOn }
      check("That let it sleep again", sleepless == false)
      await flip("Keep the screen on too") { self.options.keepDisplayAwake }
      await flip("Time runs out") { self.rule.minutes != nil }
      await press("Time runs out", role: "AXCheckBox")
      await wait { self.rule.minutes != nil }
      check("It starts with the usual length", rule.minutes == options.defaultPreset / 60)
      let picked = await pick("30 minutes", from: "4 hours")
      check("Another length", await wait { self.rule.minutes == 30 } && picked, "\(rule.minutes ?? 0)")
      await press("Keep your Mac awake", role: "AXCheckBox")
      check("On with a length: it has an end", await wait { self.noctal.state.isOn && (29...31).contains((self.rule.ends.until?.timeIntervalSinceNow ?? 0) / 60) })
      check("The panel says when it ends", await wait { self.find("AXStaticText", "Ends in") != nil })
      save("panel-on")
      await press("Keep your Mac awake", role: "AXCheckBox")
      await wait { !self.noctal.state.isOn }
      await press("Time runs out", role: "AXCheckBox")
      await wait { self.rule.minutes == nil }
      for plan in AwakeRule.Plan.allCases {
        func low() -> AwakeRule.Low? { rule.ends.low.first { $0.plan == plan } }
        let box = (plan == .codex ? "Codex" : "Claude") + " runs low", was = low() != nil
        await flip(box) { low() != nil }
        if !was {
          await press(box, role: "AXCheckBox")
          await wait { low() != nil }
        }
        // Both have the same help text, so the other one is off for this.
        let other = AwakeRule.Plan.allCases.first { $0 != plan }!, otherBox = (other == .codex ? "Codex" : "Claude") + " runs low"
        let otherWas = rule.ends.low.contains { $0.plan == other }
        if otherWas { await press(otherBox, role: "AXCheckBox"); await wait { !self.rule.ends.low.contains { $0.plan == other } } }
        await step("Uses your", by: 5) { low()?.left }
        noctal.tell(.rule(from: rule, to: start))
        await wait { self.rule == start }
      }
      await flip("Claude and Codex finish") { self.rule.ends.whenDone }
      await flip("Then put your Mac to sleep") { self.rule.ends.thenSleep }
      check("The rule is as it was", await wait { self.rule == start }, "\(rule)")
      for (button, title) in [("Settings", Self.settings), ("Usage", "Noctal · Usage"), ("Chats", Self.chats), ("iPhone", Self.phone)] {
        let shown = await showPanel()
        await press(button)
        check("\(button) opens its window", await wait { self.window(title) != nil } && shown)
        await nap(0.6)
        window(title)?.close()
      }
      _ = await showPanel(false)
      let opened = await showPanel()
      check("A second click closes the panel", await showPanel(false) && opened)
    }
    private func menu() async {
      guard let moon = Mirror.moon() else { return }
      Mirror.click(moon, right: true)
      check("A right click opens the menu", await wait { self.find("AXMenuItem", "Quit Swoop") != nil })
      check("It says how the Mac is", find("AXMenuItem", "Lid: ") != nil)
      save("menu")
      let chosen = await choose("Settings…")
      check("Settings… opens the window", await wait { self.window(Self.settings) != nil } && chosen)
    }

    // MARK: Noctal's windows

    /// The way “open Noctal's settings” does it.
    private func open(_ window: NoctalWindow, _ title: String) async -> Bool {
      _ = try? await app.grant(.open(window))
      return await wait { self.window(title) != nil && Mirror.things(in: title).count > 8 }
    }
    private func settings() async {
      let title = Self.settings, start = options
      check("The window opens", await open(.settings, title))
      await flip("Keep the screen on too", in: title) { self.options.keepDisplayAwake }
      await flip("Turn off the screen and keyboard light", in: title) { self.options.darkenDisplay }
      await flip("Mute the sound", in: title) { self.options.mute }
      await logo(in: title)
      await flip("Save battery with Low Power Mode", in: title) { self.options.lowPowerLidClosed }
      await flip("Pause other apps", in: title) { self.options.freezeOthers }
      await flip("Protect your Mac from heat", in: title) { self.options.thermalRules }
      await flip("Open Swoop when you log in", in: title) { self.options.launchAtLogin }
      check("macOS is told to open Swoop at login", heard.contains { $0.contains("open at login true") })
      await step("Use Low Power Mode below", by: 5, in: title) { self.options.lowPowerFloor }
      await step("Turn Noctal off below", by: 5, in: title) { self.options.endFloor }
      // The list of apps that always pause, the first of which goes out and comes back.
      for (name, path) in [("Always pause", \NoctalOptions.freezeList), ("Never pause", \NoctalOptions.agentList)] {
        let before = options[keyPath: path]
        await fold("", in: title, after: name)
        await press("Remove", in: title, after: name)
        let went = await wait { self.options[keyPath: path].count == before.count - 1 }
        check("\(name): one app less", went)
        let gone = before.first { !options[keyPath: path].contains($0) } ?? ""
        check("\(name): “Add an app” has apps", await offers("Choose from", from: "Add an app", in: title, after: name))
        let all = await pick("All Apps", from: "Add an app", in: title, after: name)
        check("\(name): All Apps", await wait { self.options[keyPath: path].contains(NoctalOptions.allApps) } && all)
        noctal.tell(.options(from: options, to: start))
        check("\(name): it is back", await wait { self.options[keyPath: path].contains(gone) })
        await fold("", in: title, after: name)
        await nap(0.4)
      }
      await fold("Timer lengths", in: title)
      if await wait(4, { self.field("New length", in: title) != nil }), let field = field("New length", in: title) {
        await Mirror.write("45m", in: field)
        await nap(0.3)
        await press("Add", in: title, after: "Timer lengths")
        check("A new timer length", await wait { self.options.presets.contains(2700) })
        await press("Remove", in: title, after: "45 minutes")
        check("It goes away again", await wait { self.options.presets == start.presets }, "\(options.presets)")
      } else { check("A new timer length", false, "no field") }
      await fold("Timer lengths", in: title)
      await fold("Continue tmux after an outage", in: title)
      if await wait(4, { self.field("New pane", in: title) != nil }), let field = field("New pane", in: title) {
        await Mirror.write("work:1.0", in: field)
        await nap(0.3)
        await press("Add", in: title, after: "Continue tmux after an outage")
        check("A tmux pane", await wait { self.options.tmuxTargets == ["work:1.0"] })
        await step("After", by: 10, in: title) { self.options.nudgeSeconds }
        await press("Remove", in: title, after: "work:1.0")
        check("It goes away again", await wait { self.options.tmuxTargets.isEmpty })
      } else { check("A tmux pane", false, "no field") }
      save("settings", title)
      await press("Set up…", in: title)
      if await wait(4, { self.field("iPhone hotspot name", in: title) != nil }), let name = field("iPhone hotspot name", in: title) {
        save("hotspot", title)
        await Mirror.write("Test Phone", in: name)
        await nap(0.3)
        if let secret = field("Hotspot password", in: title) { await Mirror.write("only a test", in: secret) }
        await nap(0.3)
        await press("Save", in: title)
        check("A hotspot", await wait { self.options.hotspotName == "Test Phone" })
        check("Its password is saved, and Location asked for", heard.contains { $0.contains("save the password of Test Phone") } && heard.contains { $0.contains("ask for Location") })
        await press("Test Phone…", in: title)
        await press("Stop using it", in: title)
        check("Not used any more", await wait { self.options.hotspotName.isEmpty })
      } else { check("A hotspot", false, "no field") }
      await shoot("settings", title)
      check("The settings are as they were", await wait { self.same(self.options, start) }, "\(options)")
    }
    private func phone() async {
      let title = Self.phone
      check("The window opens", await open(.phone, title))
      await flip("Include chat titles", in: title) { self.options.includeTitles }
      await press("Start sharing and show code", in: title)
      check("It shares and shows a code", await wait(8) { self.find("AXStaticText", "Private pairing code", in: title) != nil })
      await press("Hide code", in: title)
      check("The code goes away", await wait { self.find("AXButton", "Show pairing code", in: title) != nil })
      await press("Reconnect", in: title)
      await nap(2)
      try? Mirror.dump(title).write(to: seen.appendingPathComponent("phone.txt"), atomically: true, encoding: .utf8)
      check("It is there for the phone", Mirror.things(in: title).contains { $0.label == "Available on this network" })
      await press("Stop sharing and forget pairing…", in: title)
      await press("Forget pairing", in: title)
      check("It stops and forgets", await wait { self.find("AXButton", "Start sharing and show code", in: title) != nil })
    }
    private func chats() async {
      let title = Self.chats
      func rows() -> [Mirror.Thing] { Mirror.things(in: title).filter { $0.role == "AXRow" } }
      check("The window opens", await open(.chats, title))
      check("It lists the chats", await wait(40) { rows().count > 20 })
      // It goes on filling for a while, and the later checks compare with the whole list.
      // On a busy Mac it can stop for a moment, so it has to stay the same for a while.
      var (all, same) = (rows().count, 0)
      for _ in 0..<30 where same < 3 {
        await nap(1)
        let now = rows().count
        same = now == all ? same + 1 : 0
        all = now
      }
      if let field = find("AXTextField", "Search every chat", in: title) {
        await Mirror.write("swoop", in: field)
        check("Search finds fewer", await wait(8) { rows().count != all && !rows().isEmpty }, "\(rows().count) of \(all)")
        await Mirror.write("", in: field)
        check("And all of them again", await wait(8) { abs(rows().count - all) < 5 }, "\(rows().count) of \(all)")
      } else { check("Search", false, "no field") }
      let picked = await pick("Claude", from: "Show", in: title)
      check("Only Claude’s", await wait(8) { rows().count != all && !rows().isEmpty } && picked, "\(rows().count) of \(all)")
      await pick("All", from: "Show", in: title)
      await wait(8) { abs(rows().count - all) < 5 }
      await press("Archived", role: "AXCheckBox", in: title)
      check("With the archived ones", await wait(8) { rows().count > all }, "\(rows().count) of \(all)")
      await press("Archived", role: "AXCheckBox", in: title)
      await wait(8) { abs(rows().count - all) < 5 }
      // Between the chats are headings such as Today, which can't be opened.
      let list = Mirror.things(in: title)
      let chat = list.indices.dropFirst().filter { list[$0].role == "AXRow" }.dropFirst().first { row in
        let inside = list[(row + 1)...].prefix { $0.role != "AXRow" }
        return !inside.isEmpty && !inside.contains { $0.role == "AXHeading" }
      }
      if let chat { Mirror.set(list[chat], "AXSelected") }
      check("A chat opens", await wait(10) { self.find("AXStaticText", "Latest messages", in: title) != nil || self.find("AXHeading", "Latest messages", in: title) != nil })
      check("With the way to its folder and app", find("AXButton", "Show folder", in: title) != nil && Mirror.things(in: title).contains { $0.role == "AXButton" && ["Show Claude", "Open in Codex"].contains($0.label) })
      check("And its summary", await wait(60) { self.find("AXStaticText", "What happened", in: title) != nil })
    }
    private func usage() async {
      noctal.host?.show(.usage)
      func web() -> WKWebView? { window("Noctal · Usage")?.contentView as? WKWebView }
      func ask(_ script: String) async -> String { (try? await web()?.evaluateJavaScript(script)).map { "\($0)" } ?? "" }
      check("The window opens", await wait { web() != nil })
      var text = ""
      for _ in 0..<240 {
        text = await ask("document.querySelector('main')?.innerText ?? document.body.innerText")
        if text.count > 200, !text.contains("Reading your usage") { break }
        await nap(0.5)
      }
      check("It shows the usage", text.count > 200 && !text.contains("Reading your usage"), String(text.prefix(80)))
      let pages = await ask("[...document.querySelectorAll('#sidebar button:not([data-action=official])')].map(b => b.innerText.trim().split('\\n')[0]).join('|')").split(separator: "|").map(String.init)
      for (n, name) in pages.enumerated() {
        _ = await ask("[...document.querySelectorAll('#sidebar button:not([data-action=official])')][\(n)].click()")
        await nap(0.7)
        let shown = await ask("document.querySelector('main')?.innerText ?? ''")
        check("Its page “\(name)”", shown.count > 60 && !shown.contains("undefined") && !shown.contains("NaN"), "\(shown.count) letters")
      }
      check("It has pages", pages.count > 2, "\(pages.count)")
      _ = await ask("[...document.querySelectorAll('#sidebar button:not([data-action=official])')][0]?.click()")
      await nap(1)
      await shoot("usage", "Noctal · Usage")
      save("usage", "Noctal · Usage")
      check("Noctal’s switch is in its title", find("AXButton", "Sleep controls", in: "Noctal · Usage") != nil)
      await press("Sleep controls", in: "Noctal · Usage")
      check("Sleep controls open the panel", await wait { self.find("AXCheckBox", "Keep your Mac awake") != nil })
      _ = await showPanel(false)
    }

    // MARK: Swoop

    private func page() async {
      let title = Self.page, (start, startRule) = (options, rule)
      _ = try? await app.grant(.open(nil))
      check("The page opens", await wait(8) { self.find("AXCheckBox", "Keep the Mac awake", in: title) != nil })
      await shoot("page", title)
      for part in 0...5 {
        if let window = window(title) { Mirror.scroll(window, to: CGFloat(part) / 5) }
        await nap(0.5)
        save("page\(part)", title)
        if part > 0 { await shoot("page\(part)", title) }
      }
      await flip("Keep the Mac awake", in: title) { self.noctal.state.isOn }
      let two = await pick("For 2 hours", from: "", in: title, after: "Until")
      check("Until: 2 hours", await wait { self.rule.minutes == 120 } && two)
      let time = await pick("A time", from: "", in: title, after: "Until")
      check("Until: a time", await wait { self.rule.ends.until != nil } && time)
      let never = await pick("I turn it off", from: "", in: title, after: "Until")
      check("Until: I turn it off", await wait { self.rule.ends.until == nil && self.rule.minutes == nil } && never)
      if !rule.ends.whenDone { await press("Until Claude and Codex are done", role: "AXCheckBox", in: title) }
      let quiet = await pick("5 minutes", from: "Done when quiet for", in: title)
      check("Done when quiet for 5 minutes", await wait { self.rule.quiet == 300 } && quiet)
      await flip("Until Claude and Codex are done", in: title) { self.rule.ends.whenDone }
      for plan in AwakeRule.Plan.allCases {
        func low() -> AwakeRule.Low? { rule.ends.low.first { $0.plan == plan } }
        let menu = "Until \(plan.title) runs low"
        let short = await pick("5 hours", from: menu, in: title)
        check(menu + ": 5 hours", await wait { low()?.isWeek == false } && short)
        let week = await pick("This week", from: menu, in: title)
        check(menu + ": this week", await wait { low()?.isWeek == true } && week)
        let left = await pick("20%", from: "\(plan.title) has left", in: title)
        check("\(plan.title) has 20% left", await wait { low()?.left == 20 } && left)
        let none = await pick("Never", from: menu, in: title)
        check(menu + ": never", await wait { low() == nil } && none)
      }
      await flip("Then put it to sleep", in: title) { self.rule.ends.thenSleep }
      noctal.tell(.rule(from: rule, to: startRule))
      check("The rule is as it was", await wait { self.rule == startRule })
      await flip("Turn off the screen and keyboard light", in: title) { self.options.darkenDisplay }
      await flip("Mute the sound", in: title) { self.options.mute }
      await logo(in: title)
      await flip("Use Low Power Mode", in: title) { self.options.lowPowerLidClosed }
      await flip("Pause Docker", in: title) { self.options.pauseDocker }
      await flip("Pause other apps", in: title) { self.options.freezeOthers }
      await flip("Protect the Mac from heat", in: title) { self.options.thermalRules }
      await flip("Keep the screen on too", in: title) { self.options.keepDisplayAwake }
      await flip("Open Swoop when you log in to the Mac", in: title) { self.options.launchAtLogin }
      await flip("Show chat titles there", in: title) { self.options.includeTitles }
      await flip("Reach the Mac from anywhere with it", in: title) { self.options.reachAway }
      for (label, item, value) in [
        ("Use Low Power Mode under", "25%", { self.options.lowPowerFloor == 25 }), ("Turn Noctal off under", "15%", { self.options.endFloor == 15 }),
        ("Usual length", "2 hours", { self.options.defaultPreset == 7200 }), ("After being offline for", "120 seconds", { self.options.nudgeSeconds == 120 }),
        ("Add a length", "45 minutes", { self.options.presets.contains(2700) }),
      ] as [(String, String, () -> Bool)] {
        let picked = await pick(item, from: label, in: title)
        check("\(label): \(item)", await wait { value() } && picked)
      }
      await press("Remove 45 minutes", in: title)
      check("That length goes away again", await wait { !self.options.presets.contains(2700) })
      for (name, path) in [("Always pause", \NoctalOptions.freezeList), ("Never pause", \NoctalOptions.agentList)] {
        let before = options[keyPath: path]
        await fold("", in: title, after: name)
        await press("Remove ", in: title, after: name)
        check("\(name): one app less", await wait { self.options[keyPath: path].count == before.count - 1 })
        check("\(name): “Add an app” opens", await offers("", from: "Add an app", in: title, after: name))
        let all = await pick("All Apps", from: "Add an app", in: title, after: name)
        check("\(name): All Apps", await wait { self.options[keyPath: path].contains(NoctalOptions.allApps) } && all)
        await press("Remove All Apps", in: title, after: name)
        check("\(name): All Apps goes away again", await wait { !self.options[keyPath: path].contains(NoctalOptions.allApps) })
        await fold("", in: title, after: name)
        await nap(0.4)
      }
      await show("AXTextField", "Pane", in: title)
      if let field = find("AXTextField", "Pane", in: title) {
        await Mirror.write("work:1.0", in: field)
        await nap(0.3)
        await press("Add", in: title, after: "tmux")
        check("A tmux pane", await wait { self.options.tmuxTargets == ["work:1.0"] })
        await press("Remove work:1.0", in: title)
        check("It goes away again", await wait { self.options.tmuxTargets.isEmpty })
      } else { check("A tmux pane", false, "no field") }
      await show("AXTextField", "Hotspot name", in: title)
      if let name = find("AXTextField", "Hotspot name", in: title), let secret = find("AXTextField", "Password", in: title) {
        await Mirror.write("Test Phone", in: name)
        await nap(0.3)
        await Mirror.write("only a test", in: secret)
        await nap(0.3)
        await press("Join this hotspot", in: title)
        check("A hotspot", await wait { self.options.hotspotName == "Test Phone" })
        check("Its password is saved, and Location asked for", heard.contains { $0.contains("save the password of Test Phone") } && heard.contains { $0.contains("ask for Location") })
        check("It says that it joins it", await wait { self.find("AXStaticText", "Joins “Test Phone”", in: title) != nil })
        await press("Stop using this hotspot", in: title)
        check("Not used any more", await wait { self.options.hotspotName.isEmpty })
        // The name came from the old Noctal, and macOS kept the password for that app.
        var moved = options
        moved.hotspotName = "Old Phone"
        noctal.tell(.options(from: options, to: moved))
        check("It asks for a password that isn’t here", await wait(8) { self.find("AXStaticText", "“Old Phone” needs its password", in: title) != nil })
        check("So does the moon’s menu", await wait(8) { self.noctal.state.lines?.contains { $0.contains("“Old Phone” needs its password") } == true })
        if let secret = find("AXTextField", "Password", in: title) { await Mirror.write("only a test", in: secret) }
        await nap(0.3)
        await press("Join this hotspot", in: title)
        check("The name was filled in already", await wait(8) { self.find("AXStaticText", "Joins “Old Phone”", in: title) != nil })
        check("The menu is content too", await wait(8) { self.noctal.state.lines?.contains { $0.contains("needs its password") } == false })
        await press("Stop using this hotspot", in: title)
        check("Not used any more either", await wait { self.options.hotspotName.isEmpty })
      } else { check("A hotspot", false, "no field") }
      noctal.tell(.options(from: options, to: start))
      check("The settings are as they were", await wait { self.same(self.options, start) }, "\(options)")
      for (button, window) in [("Noctal settings…", Self.settings), ("Noctal for iPhone…", Self.phone), ("Claude and Codex chats…", Self.chats), ("Usage and tokens…", "Noctal · Usage")] {
        await press(button, in: title)
        check("“\(button)” opens it", await wait { self.window(window) != nil })
        self.window(window)?.close()
      }
    }
    /// Swoop's own menu, which has a part of this too.
    private func swoop() async {
      func menu() -> NSMenu? { app.makeMenu().items.compactMap(\.submenu).first { $0.items.contains { $0.title == "Let it sleep" } } }
      func use(_ title: String) -> Bool {
        guard let menu = menu(), let n = menu.items.firstIndex(where: { $0.title == title && $0.isEnabled }) else { return false }
        menu.performActionForItem(at: n)
        return true
      }
      check("Until I turn it off", use("Until I turn it off"))
      check("It is on", await wait { self.noctal.rule == AwakeRule() && self.sleepless == true })
      check("The menu says so", app.makeMenu().items.contains { $0.title.hasPrefix("Awake ") })
      for length in options.presets {
        let name = "For " + NoctalRule.words(length / 60), was = use(name)
        check(name, await wait { abs((self.noctal.rule?.until?.timeIntervalSinceNow ?? 0) - Double(length)) < 90 } && was)
      }
      check("Until Claude and Codex are done", use("Until Claude and Codex are done"))
      check("It has that rule", await wait { self.noctal.rule == AwakeRule(whenDone: true) })
      check("Let it sleep", use("Let it sleep"))
      check("It is off", await wait { self.noctal.rule == nil && self.sleepless == false })
      check("More… opens the page", use("More…"))
      check("The page is there", await wait { self.window(Self.page) != nil })
      // What Swoop does when somebody says it.
      let said = try? await app.grant(.keep(AwakeRule(until: Date().addingTimeInterval(7200), thenSleep: true)))
      check("By voice: on", said?.hasPrefix("Your Mac stays awake") == true && noctal.rule?.thenSleep == true, said ?? "")
      let off = try? await app.grant(.allow)
      check("By voice: off", off == "Your Mac can sleep again." && noctal.rule == nil, off ?? "")
    }

    /// Started once more with Noctal's old options from Terminal, which the one that is open has to follow.
    private func startOptions() async {
      func start(_ options: String...) async -> Bool {
        let second = Process()
        second.executableURL = Bundle.main.executableURL
        second.arguments = ["--lab"] + options
        guard (try? second.run()) != nil else { return false }
        defer { if second.isRunning { second.terminate() } }
        return await wait(10) { !second.isRunning } && second.terminationStatus == 0
      }
      check("A second copy closes itself", await start(), "it stayed open")
      check("--keep-awake-indefinitely", await start("--keep-awake-indefinitely"), "the second one didn’t quit")
      check("It is on", await wait { self.noctal.rule == AwakeRule() && self.sleepless == true })
      check("--keep-awake-until-agents-finish", await start("--keep-awake-until-agents-finish"))
      check("It has that rule", await wait { self.noctal.rule == AwakeRule(whenDone: true) })
      check("--codex-left=3 --or-agents-idle", await start("--codex-left=3", "--or-agents-idle"))
      check("It has both", await wait { self.noctal.rule == AwakeRule(whenDone: true, low: [.init(.codex, isWeek: true, left: 3)]) })
      let was = noctal.rule
      check("--codex-left=300", await start("--codex-left=300"))
      await nap(1)
      check("That changes nothing", noctal.rule == was)
      check("--chats", await start("--chats"))
      check("The chats are there", await wait(8) { self.window(Self.chats) != nil })
      check("--pair-iphone", await start("--pair-iphone"))
      check("The iPhone window is there", await wait(8) { self.window(Self.phone) != nil })
      try? await noctal.allow()
      check("It is off", await wait { self.noctal.rule == nil && self.sleepless == false })
    }

    // MARK: Quitting

    private static let kept = AwakeRule(low: [.init(.claude, isWeek: true, left: 5)], thenSleep: true)
    /// The last thing is the menu's own Quit Swoop. With something on, that has to be there again after the next start.
    private func quit(on: Bool) async {
      if on { try? await noctal.keep(Self.kept) }
      guard let moon = Mirror.moon() else { return note("note   no moon to quit from") }
      // Switching Spaces closes an open menu.
      for _ in 0..<3 {
        Mirror.click(moon, right: true)
        if await choose("Quit Swoop") { return }
        note("note   the moon’s menu didn’t have Quit Swoop, active: \(NSApp.isActive)")
        await nap(1)
      }
    }
    /// After Quit Swoop. `Tools/lab/moon` ends this one the way an update does.
    private func again() async {
      check("Swoop goes on with what was on", await wait(10) { self.noctal.rule == Self.kept && self.sleepless == true }, "\(String(describing: noctal.rule))")
    }
    /// After an update, which left everything on.
    private func adopt() async {
      check("The next Swoop goes on with it", await wait(10) { self.noctal.rule == Self.kept }, "\(String(describing: noctal.rule))")
      try? await noctal.allow()
      check("It can still let the Mac sleep", await wait { self.noctal.rule == nil && self.sleepless == false })
    }
  }

  extension AppDelegate {
    func runLabMoon(_ only: String?) async {
      openNoctal()
      await MoonCheck(self).run(only)
    }
  }
#endif
