import CoreGraphics
import Foundation
import Network

/// `Tools/lab/pocket-moon` pairs with a test copy of Swoop over the iPhone app's own connection, uses all of Noctal from
/// there, and says whether the Mac did it. Titles and words of chats are only counted.
@main
@MainActor
final class PocketMoon {
  private let lab: URL
  private var wrong = 0
  private var wire: Wire!
  private var (care, usage) = (MacCare(), UsageReport?.none)
  private var (lists, pages, troubles) = ([String: [ChatLine]](), [String: ChatPage](), [String]())
  private var glimpses = [Glance]()
  private var (state, options) = (NoctalState(), NoctalOptions())
  private var (histories, costs, apps, exported) = ([UsageHistory](), [String: ChatCost](), [NoctalSetup.App]?.none, [ExportState]())

  static func main() async {
    let phone = PocketMoon(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
    do { try await phone.run() } catch { phone.check("The connection", false, error.localizedDescription) }
    print(phone.wrong == 0 ? "PASSED" : "FAILED: \(phone.wrong)")
    exit(phone.wrong == 0 ? 0 : 1)
  }
  private init(_ lab: URL) { self.lab = lab }

  private func check(_ name: String, _ ok: Bool, _ why: String = "") {
    if !ok { wrong += 1 }
    print((ok ? "ok     " : "WRONG  ") + name + (ok || why.isEmpty ? "" : ": " + why))
    fflush(stdout)
  }
  @discardableResult
  private func wait(_ seconds: Double = 5, _ test: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
      if test() { return true }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return test()
  }
  /// What the test copy would have done to the Mac.
  private var heard: [Substring] { ((try? String(contentsOf: lab.appendingPathComponent("heard.txt"), encoding: .utf8)) ?? "").split(separator: "\n") }
  private func heard(_ words: String) -> Bool { heard.contains { $0.contains(words) } }
  /// With a code, or with what replaced it the first time.
  private func connect(_ id: String, _ known: Pairing? = nil) async throws -> (Wire, Welcome) {
    let code = (try? String(contentsOf: lab.appendingPathComponent("phone-code.txt"), encoding: .utf8)) ?? ""
    guard var pairing = known ?? Pairing(link: code) else { throw Trouble("There is no code.") }
    pairing.hosts = ["127.0.0.1"]
    let (wire, welcome) = try await Wire.connect(pairing, .talk, as: Device(id: id, name: "Test phone"))
    if welcome.renewed != nil { wire.send(.kept) }
    return (wire, welcome)
  }
  /// The way a widget or a button in a notification does it: it comes, says one thing, hears how things are and is gone.
  private func glance(_ known: Pairing, _ message: PhoneMessage = .glance(false), patience: Double = 12) async -> Glance? {
    var pairing = known
    pairing.hosts = ["127.0.0.1"]
    guard let (wire, _) = try? await Wire.connect(pairing, .glance, as: Device(id: "pocket-moon", name: "Test phone"), wakes: false) else { return nil }
    defer { wire.close() }
    wire.send(message)
    let late = Task {
      try await Task.sleep(for: .seconds(patience))
      wire.close()
    }
    defer { late.cancel() }
    do {
      for try await packet in wire.packets {
        switch packet.fromMac {
        case .glance(let new): return new
        case .trouble(let text): troubles.append(text)
        default: break
        }
      }
    } catch {}
    return nil
  }
  private func hear(_ packet: Packet) {
    switch packet.fromMac {
    case .care(let new):
      care = new
      if let noctal = new.noctal { (state, options) = (noctal, noctal.setup?.settings ?? options) }
    case .usage(let new): usage = new
    case .glance(let new): glimpses.append(new)
    case .chats(let search, let found): lists[search] = found
    case .chat(let page): pages[page.id + (page.summary == nil ? "" : " summed up")] = page
    case .trouble(let text): troubles.append(text)
    case .history(let new): histories.append(new)
    case .cost(let new): costs[new.id] = new
    case .apps(let new): apps = new
    case .export(let new): exported.append(new)
    default: break
    }
  }
  /// What the Mac says didn't work, once. It is asked for, so it isn't trouble.
  private func refusal(_ message: PhoneMessage) async -> String? {
    let before = troubles.count
    wire.send(message)
    await wait(10) { self.troubles.count > before }
    guard troubles.count > before else { return nil }
    return troubles.removeLast()
  }
  /// Everything else from Noctal's windows on the Mac. Names of chats and projects are only counted.
  private func rest() async {
    print("— the logo")
    let first = state.logo
    check("It has one", first != nil)
    tell(.logo(25))
    check("25%", await wait { self.state.logo?.percent == 25 && self.state.logo?.follows == false } && heard("Apple logo 25%"), "\(String(describing: state.logo))")
    tell(.logo(nil))
    check("With the screen again", await wait { self.state.logo?.follows == true } && heard("Apple logo follows the screen"))
    tell(.logo(100))
    check("100%", await wait { self.state.logo?.percent == 100 && self.state.logo?.follows == false })
    if let first {
      tell(.logo(first.follows ? nil : first.percent))
      check("As it was", await wait { self.state.logo?.follows == first.follows && (first.follows || self.state.logo?.percent == first.percent) })
    }

    print("— all usage")
    let start = Date()
    wire.send(.history)
    check("Every day is there", await wait(60) { !self.histories.isEmpty } && histories[0].problem == nil && !histories[0].days.isEmpty, histories.first?.problem ?? "nothing came")
    print("       After \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    guard let history = histories.first else { return }
    for plan in AwakeRule.Plan.allCases {
      let (all, week) = (history.sums(plan, .all), history.sums(plan, .week))
      check("\(plan.title) adds up", all.tokens.total > 0 && all.tokens.total >= week.tokens.total && all.models.reduce(0) { $0 + $1.tokens.total } == all.tokens.total
        && all.projects.reduce(0) { $0 + $1.tokens.total } == all.tokens.total && all.chats.reduce(0) { $0 + $1.tokens } == all.tokens.total
        && all.days.reduce(0) { $0 + $1.tokens.total } == all.tokens.total && all.tools.reduce(0) { $0 + $1.calls } == all.calls, "\(all.tokens.total), \(all.chats.count) chats")
    }
    wire.send(.history)
    check("Asked again it is the same one", await wait(3) { self.histories.count == 2 } && histories.last == history)

    print("— a chat’s cost, and opening it")
    if let codex = history.chats.first(where: { $0.plan == .codex && $0.isMissing != true }) {
      wire.send(.cost(codex.id))
      check("It answers", await wait(40) { self.costs[codex.id] != nil })
      let cost = costs[codex.id]
      print("       " + (cost?.problem ?? (cost?.estimated == nil && cost?.billed == nil && cost?.credits == nil ? "No cost is named." : "A cost is named.")))
      wire.send(.show(chat: codex.id, folder: false))
      check("Opens a chat with Codex", await wait(10) { self.heard("open codex://threads/" + codex.id) })
    } else { check("It answers", false, "no chat") }
    wire.send(.cost("--help"))
    check("Something else isn’t a chat", await wait { self.costs["--help"]?.problem != nil })
    if let claude = lists[""]?.first(where: { $0.plan == .claude && $0.web == nil }) {
      wire.send(.show(chat: claude.id, folder: false))
      check("Opens Claude", await wait(10) { self.heard.contains { $0.contains("open file:") && $0.contains("Claude") } })
      let before = heard.count
      wire.send(.show(chat: claude.id, folder: true))
      check("Opens its folder", await wait(10) { self.heard.dropFirst(before).contains { $0.contains("open file:") } })
    } else { check("Opens Claude", false, "no chat") }
    check("A chat that isn’t there", await refusal(.show(chat: "00000000-0000-0000-0000-000000000000", folder: false)) != nil)
    check("Nor is a path one", await refusal(.show(chat: "../../../Applications", folder: true)) != nil)

    print("— the Mac’s apps")
    wire.send(.apps)
    check("All of them", await wait(20) { self.apps != nil } && (apps?.count ?? 0) > 20 && apps?.contains { $0.id == "com.apple.Safari" } == true, "\(apps?.count ?? 0)")

    print("— an export")
    await export()
  }
  /// A small one, made up here. It goes into the test copy's own list.
  private func export() async {
    let id = UUID().uuidString.lowercased()
    let chats: [[String: Any]] = [[
      "uuid": id, "name": "Pocket moon export", "created_at": "2026-11-01T10:00:00Z", "updated_at": "2026-11-01T10:05:00Z",
      "chat_messages": [
        ["uuid": UUID().uuidString.lowercased(), "sender": "human", "text": "How far is the moon?", "created_at": "2026-11-01T10:00:00Z"],
        ["uuid": UUID().uuidString.lowercased(), "sender": "assistant", "text": "About 384,400 km.", "created_at": "2026-11-01T10:05:00Z"],
      ],
    ]]
    guard let data = try? JSONSerialization.data(withJSONObject: chats) else { return check("An export", false) }
    let (file, half) = (UUID(), data.count / 2)
    func part(_ start: Int, _ end: Int) -> PhoneMessage { .export(ExportPart(id: file, plan: .claude, isZip: false, start: start, size: data.count, data: data.subdata(in: start..<end))) }
    wire.send(part(half, data.count))
    check("Not from the middle", await wait { self.exported.last?.problem != nil })
    exported = []
    wire.send(part(0, half))
    check("The first part", await wait { self.exported.last?.got == half }, exported.last?.problem ?? "")
    wire.send(part(half, data.count))
    check("The rest, and it is read", await wait(40) { self.exported.count == 2 } && exported.last?.chats == 1, exported.last?.problem ?? "\(String(describing: exported.last))")
    wire.send(.chats("Pocket moon export"))
    check("Its chat is in the list", await wait(30) { self.lists["Pocket moon export"]?.contains { $0.id == id && $0.web != nil } == true })
    wire.send(.show(chat: id, folder: false))
    check("And opens on the web", await wait(10) { self.heard("open https://claude.ai/chat/" + id) })
  }
  private func tell(_ wish: NoctalWish) { wire.send(.noctal(wish)) }
  /// Changes one thing the way the app does, waits until the Mac says it is so, and changes it back.
  private func change(_ name: String, _ edit: (inout NoctalOptions) -> Void) async {
    let before = options
    var after = before
    edit(&after)
    guard after != before else { return check(name, false, "nothing to change") }
    tell(.options(from: before, to: after))
    let went = await wait { self.options == after }
    let saw = options
    tell(.options(from: options, to: before))
    let back = await wait { self.options == before }
    check(name, went && back, went ? "it doesn’t go back" : "it is \(saw)")
  }
  private func rule(_ name: String, _ edit: (inout NoctalRule) -> Void) async {
    let before = state.rule
    var after = before
    edit(&after)
    tell(.rule(from: before, to: after))
    check(name, await wait { self.state.rule == after }, "\(state.rule)")
  }

  /// The iPhone's widgets, Live Activities and notifications.
  private func widgets(_ known: Pairing, _ wire: Wire) async {
    print("— outside the app")
    let start = Date()
    let first = await glance(known)
    check("A widget hears about the Mac", first?.mac.isEmpty == false && first?.battery != nil && first?.windows.isEmpty == false, "\(first?.windows.count ?? -1) limits")
    print("       After \(Int(Date().timeIntervalSince(start) * 1000)) ms, with \(first?.jobs.count ?? 0) chats")
    check("It doesn’t end the app’s own connection", await wait(2) { !self.state.isOn })
    tell(.on)
    let isStill = await wait { self.state.isOn }
    check("Which still works", isStill)
    let off = await glance(known, .noctal(.off))
    // The answer comes over its own connection, so the app's may hear it a moment later.
    let isOff = await wait { !self.state.isOn }
    check("The button turns Noctal off", off?.isAwake == false && isOff, "the answer says \(off.map { $0.isAwake ? "on" : "off" } ?? "nothing"), the app \(state.isOn ? "on" : "off")")
    let until = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate + 5400).rounded())
    let longer = await glance(known, .awake(AwakeRule(until: until)))
    check("An hour more", longer?.ends == until, "\(String(describing: longer?.ends))")
    wire.send(.glance(true))
    check("The app is told at once", await wait { self.glimpses.last?.ends == until })
    let count = glimpses.count
    _ = await glance(known, .noctal(.off))
    check("And again when it changes", await wait { self.glimpses.count > count && self.glimpses.last?.isAwake == false })
    // A question that isn't there any more, and things a widget has no business with.
    _ = await glance(known, .answer(UUID(), true))
    check("An old question is let go, and it says so", troubles.count == 1, "\(troubles)")
    troubles = []
    check("It can’t do more than that", await glance(known, .lock, patience: 2) == nil && !heard("lock"))
    async let many = withTaskGroup(of: Bool.self) { group in
      for _ in 0..<4 { group.addTask { await self.glance(known) != nil } }
      return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
    }
    let got = await many
    check("Four widgets at once", got == 4, "\(got)")
    wire.send(.glance(false))
  }

  private func run() async throws {
    print("— pairing")
    let (wire, welcome) = try await connect("pocket-moon")
    self.wire = wire
    check("It pairs and connects", welcome.renewed != nil)
    check("The Mac says it has all of Noctal", welcome.tellsUsage == true && welcome.takesCare == true)
    let ears = Task { for try await packet in wire.packets { self.hear(packet) } }
    defer { ears.cancel() }
    wire.send(.care(true))
    check("It hears about the Mac", await wait { self.state.setup != nil })
    let (firstOptions, firstRule) = (options, state.rule)
    check("With the battery and the plans", await wait(60) { self.care.battery != nil && !self.care.limits.isEmpty }, "\(care.limits.count) limits")
    check("With apps to choose from", !(state.setup?.running.isEmpty ?? true) && !(state.setup?.listed.isEmpty ?? true))

    print("— on and off")
    tell(.off)
    await wait { !self.state.isOn }
    let start = Date()
    tell(.on)
    let isOn = await wait { self.state.isOn && self.care.rule != nil }
    check("On", isOn && heard("disablesleep true"))
    print("       The phone knows after \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    tell(.off)
    check("Off", await wait { !self.state.isOn && self.care.rule == nil })

    print("— when it stops")
    await rule("Only when I turn it off") { $0 = NoctalRule() }
    await rule("After 90 minutes") { $0.minutes = 90 }
    tell(.on)
    check("On for 90 minutes", await wait { (85...91).contains((self.state.rule.ends.until?.timeIntervalSinceNow ?? 0) / 60) }, "\(state.rule)")
    tell(.off)
    await wait { !self.state.isOn }
    await rule("Until a time") { ($0.minutes, $0.ends.until) = (nil, Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate + 7200).rounded())) }
    await rule("When Claude and Codex finish") { ($0.ends.until, $0.ends.whenDone) = (nil, true) }
    await rule("After 10 minutes of quiet") { $0.quiet = 600 }
    for plan in AwakeRule.Plan.allCases {
      await rule("When \(plan.title) has 5% left this week") { $0.ends.low.append(.init(plan, isWeek: true, left: 5)) }
      await rule("When \(plan.title) has 20% left for 5 hours") { $0.ends.low = $0.ends.low.filter { $0.plan != plan } + [.init(plan, isWeek: false, left: 20)] }
    }
    await rule("Then sleep") { $0.ends.thenSleep.toggle() }
    tell(.on)
    check("On with all of these", await wait { self.state.isOn && self.state.rule.ends.low.count == 2 && self.state.rule.ends.whenDone })
    await rule("Another rule while it is on") { $0.ends.low.removeAll() }
    tell(.off)
    await wait { !self.state.isOn }
    await rule("The rule from before") { $0 = firstRule }

    print("— settings")
    await change("Keep the screen on too") { $0.keepDisplayAwake.toggle() }
    await change("Lid closed: turn the screen off") { $0.darkenDisplay.toggle() }
    await change("Lid closed: Low Power Mode") { $0.lowPowerLidClosed.toggle() }
    await change("Lid closed: mute") { $0.mute.toggle() }
    await change("Lid closed: pause Docker") { $0.pauseDocker.toggle() }
    await change("Lid closed: pause other apps") { $0.freezeOthers.toggle() }
    await change("Low Power Mode under") { $0.lowPowerFloor = 25 }
    await change("Turn off under") { $0.endFloor = 15 }
    await change("Protect from heat") { $0.thermalRules.toggle() }
    await change("A new length") { $0.presets = ($0.presets + [2700]).sorted() }
    await change("One length less") { $0.presets.removeFirst() }
    await change("Another usual length") { $0.defaultPreset = 7200 }
    if let app = state.setup?.running.first(where: { !options.freezeList.contains($0.id) && !options.agentList.contains($0.id) }) {
      await change("Always pause an app") { $0.freezeList.append(app.id) }
      await change("Never pause an app") { $0.agentList.append(app.id) }
    } else { check("Always pause an app", false, "no app to choose") }
    await change("Don’t always pause one") { $0.freezeList.removeLast() }
    await change("A tmux pane") { $0.tmuxTargets.append("work:1.0") }
    await change("Offline for") { $0.nudgeSeconds = 300 }
    await change("Open Swoop at login") { $0.launchAtLogin.toggle() }
    check("macOS is told", heard("open at login"))
    await change("Chat titles in the old phone app") { $0.includeTitles.toggle() }
    await change("Reach the Mac from anywhere with it") { $0.reachAway.toggle() }
    tell(.hotspot(name: "Test Phone", password: "only a test"))
    check("A hotspot", await wait { self.options.hotspotName == "Test Phone" } && heard("save the password of Test Phone"))
    var none = options
    none.hotspotName = ""
    tell(.options(from: options, to: none))
    check("Its password is there", await wait { self.state.setup?.lacksPassword == false })
    check("Not used any more", await wait { self.options.hotspotName.isEmpty })
    none.hotspotName = "Old Phone"
    tell(.options(from: options, to: none))
    check("A hotspot whose password is missing", await wait { self.options.hotspotName == "Old Phone" && self.state.setup?.lacksPassword == true })
    none.hotspotName = ""
    tell(.options(from: options, to: none))
    check("Gone as well", await wait { self.options.hotspotName.isEmpty && self.state.setup?.lacksPassword == false })
    // Somebody else changed something in between, and this phone hasn't seen it.
    let stale = options
    var (one, other) = (stale, stale)
    one.mute.toggle()
    other.endFloor = 20
    tell(.options(from: stale, to: one))
    tell(.options(from: stale, to: other))
    check("Two changes at once both stay", await wait { self.options.mute == one.mute && self.options.endFloor == 20 })
    var last = firstOptions
    last.hotspotName = options.hotspotName
    tell(.options(from: options, to: last))
    check("The settings are as they were", await wait { self.options == last }, "\(options)")

    print("— what a phone app from before sends")
    wire.send(.awake(AwakeRule(whenDone: true)))
    check("Awake with a rule", await wait { self.care.rule == AwakeRule(whenDone: true) && self.state.isOn })
    wire.send(.awake(nil))
    check("It may sleep again", await wait { self.care.rule == nil && !self.state.isOn })
    for item in care.switches {
      wire.send(.flip(item.id, !item.isOn))
      let went = await wait { self.care.switches.first { $0.id == item.id }?.isOn == !item.isOn }
      wire.send(.flip(item.id, item.isOn))
      check("Its switch “\(item.title)”", await wait { self.care.switches.first { $0.id == item.id }?.isOn == item.isOn } && went)
    }
    let levels = (care.saver, care.floor)
    wire.send(.floors(saver: 30, floor: 5))
    check("Its battery levels", await wait { self.care.saver == 30 && self.care.floor == 5 && self.options.lowPowerFloor == 30 })
    wire.send(.floors(saver: levels.0, floor: levels.1))
    await wait { self.care.saver == levels.0 }
    tell(.on)
    await wait { self.state.isOn }
    tell(.quit)
    check("Quit turns it off", await wait { !self.state.isOn })
    tell(.open)
    tell(.on)
    await wait { self.state.isOn }
    wire.send(.sleep)
    check("Sleep turns it off first, then the Mac sleeps", await wait { !self.state.isOn && self.heard.contains { $0.hasSuffix("Mac: sleep") } })

    print("— usage")
    wire.send(.usage(true))
    check("It hears what was used", await wait(20) { self.usage?.windows.isEmpty == false }, "\(String(describing: usage).prefix(200))")
    if let usage {
      check("Of both plans", Set(usage.windows.map(\.plan)).count == 2, "\(usage.windows.map(\.id))")
      check("With what the chart shows", !usage.trail.isEmpty && usage.trail == usage.trail.sorted { $0.at < $1.at })
      check("And what is running", !usage.jobs.isEmpty, "\(usage.jobs.count)")
    }
    // As the app waits: until the Mac isn't asking any more and the time is a new one.
    let before = usage?.at
    wire.send(.checkUsage)
    check("Asking again brings news", await wait(60) { self.usage?.at != before && self.usage?.isChecking == false }, usage?.trouble ?? "")
    wire.send(.usage(false))

    print("— chats")
    wire.send(.chats(""))
    check("The newest chats", await wait(30) { (self.lists[""]?.count ?? 0) > 20 }, "\(lists[""]?.count ?? 0)")
    wire.send(.chats("swoop"))
    check("A search", await wait(30) { (self.lists["swoop"]?.count ?? 0) > 0 }, "\(lists["swoop"]?.count ?? 0)")
    check("It says where the words are", lists["swoop"]?.contains { $0.found != nil } == true)
    if let chat = lists[""]?.first(where: { $0.web == nil && !$0.isBusy }) {
      wire.send(.chat(chat.id, summarized: false))
      check("A chat’s newest words", await wait(20) { self.pages[chat.id]?.words.isEmpty == false })
      wire.send(.chat(chat.id, summarized: true))
      check("Its catch-up", await wait(120) { self.pages[chat.id + " summed up"]?.catchUp != nil }, pages[chat.id + " summed up"]?.summary ?? "nothing came")
      wire.send(.chat(chat.id, summarized: false))
      pages[chat.id] = nil
      check("Kept for the next time", await wait(20) { self.pages[chat.id]?.catchUp != nil })
    } else { check("A chat’s newest words", false, "no chat") }

    check("This Mac tells the rest of Noctal too", welcome.tellsHistory == true)
    await rest()

    print("— two devices")
    try? await Task.sleep(for: .seconds(1.5))
    let (second, _) = try await connect("pocket-moon-2")
    second.send(.noctal(.on))
    check("What one changes, the other sees", await wait { self.state.isOn })
    second.send(.noctal(.off))
    await wait { !self.state.isOn }
    second.send(.unpair)
    if let known = welcome.renewed { await widgets(known, wire) }
    check("Nothing went wrong on the Mac", troubles.isEmpty && state.problem.isEmpty, (troubles + [state.problem]).joined(separator: " / "))

    print("— a Mac that woke up for a moment")
    guard let known = welcome.renewed else { return }
    wire.close(after: true)
    try? await Task.sleep(for: .seconds(1.5))
    let half = lab.appendingPathComponent("mac/half")
    try? FileManager.default.createDirectory(at: half.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data("yes".utf8).write(to: half)
    defer { try? FileManager.default.removeItem(at: half) }
    let quiet = heard.count
    let asleep = await glance(known)
    check("A widget hears that it sleeps", asleep?.isAsleep == true)
    try? await Task.sleep(for: .seconds(2))
    check("And doesn’t keep it awake", !heard.dropFirst(quiet).contains { $0.contains("disablesleep true") })
    let woken = await glance(known, .noctal(.on))
    check("A button that turns Noctal on does", woken?.isAwake == true && heard.dropFirst(quiet).contains { $0.contains("disablesleep true") })
    let rests = await glance(known, .noctal(.off))
    check("And off again", rests?.isAwake == false)
    await wait(40) { self.heard.last.map { $0.contains("disablesleep false") } ?? false }
    let soFar = heard.count
    let (third, again) = try await connect("pocket-moon", known)
    check("It comes back without a code", again.renewed == nil)
    check("The Mac stays awake for it", await wait { self.heard.dropFirst(soFar).contains { $0.contains("disablesleep true") } })
    let more = Task { for try await packet in third.packets { self.hear(packet) } }
    care = MacCare()
    third.send(.care(true))
    check("That isn’t Noctal being on", await wait { self.care.noctal != nil && !self.state.isOn })
    more.cancel()
    third.close(after: true)
    // Somebody who can't get in keeps trying all the while.
    let stranger = Task {
      while !Task.isCancelled {
        let knock = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: welcome.port) ?? 1, using: .tcp)
        knock.start(queue: .main)
        try? await Task.sleep(for: .seconds(4))
        knock.cancel()
      }
    }
    defer { stranger.cancel() }
    check("And sleeps again a moment after it is gone, whoever else knocks", await wait(40) { self.heard.dropFirst(soFar).contains { $0.contains("disablesleep false") } })
    try? FileManager.default.removeItem(at: half)
    let (fourth, _) = try await connect("pocket-moon", known)
    fourth.send(.unpair)
    try? await Task.sleep(for: .seconds(1))
    let fifth = try? await connect("pocket-moon", known)
    check("Once it is forgotten, it can’t come back", fifth == nil)
  }
}
