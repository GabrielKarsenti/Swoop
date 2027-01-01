import AppKit
import Combine
import NoctalKit
import Policy

/// Noctal, the person's plans and their chats, from the iPhone or iPad.
extension PhoneLink {
  /// The settings that a phone app from before 4.4 shows as switches. Newer ones show all of Noctal's.
  private static let switches: [(id: String, title: String, path: WritableKeyPath<NoctalOptions, Bool>)] = [
    ("screen", "Keep the screen on too", \.keepDisplayAwake),
    ("dark", "Lid closed: turn the screen off", \.darkenDisplay),
    ("mutes", "Lid closed: mute the sound", \.mute),
    ("saves", "Lid closed: use Low Power Mode", \.lowPowerLidClosed),
    ("heat", "Save power when hot, and stop when very hot", \.thermalRules),
  ]
  func care(_ guest: Guest, _ on: Bool) {
    guard on, let app else { return guest.caring = nil }
    let (plans, noctal) = (app.plans, app.noctal)
    var last: MacCare?
    func send(_ guest: Guest) {
      let now = care(noctal, plans)
      guard now != last else { return }
      last = now
      guest.send(.care(now))
    }
    send(guest)
    let changes = noctal.objectWillChange.merge(with: plans.objectWillChange).receive(on: RunLoop.main)
      .throttle(for: .milliseconds(200), scheduler: RunLoop.main, latest: true)
      .sink { [weak guest] _ in MainActor.assumeIsolated { if let guest { send(guest) } } }
    let watch = Task { await noctal.watch() }
    guest.caring = AnyCancellable {
      changes.cancel()
      watch.cancel()
    }
    Task { await plans.refresh(after: 300) }
  }
  private func care(_ noctal: Noctal, _ plans: Plans) -> MacCare {
    var now = MacCare()
    let power = Machine.power
    let options = noctal.state.setup?.settings ?? NoctalOptions()
    (now.rule, now.battery, now.isCharging, now.limits) = (noctal.rule, power.battery, power.isCharging, plans.limits)
    (now.note, now.noctal, now.saver, now.floor) = (noctal.state.problem, noctal.state, options.lowPowerFloor, options.endFloor)
    now.switches = Self.switches.map { .init(id: $0.id, title: $0.title, isOn: options[keyPath: $0.path]) }
    return now
  }
  private func change(_ edit: (inout NoctalOptions) -> Void) {
    guard let noctal = app?.noctal, let old = noctal.state.setup?.settings else { return }
    var new = old
    edit(&new)
    noctal.tell(.options(from: old, to: new))
  }
  /// How much was used and by what, for as long as the phone shows it.
  func usage(_ guest: Guest, _ on: Bool) {
    guard on, let host = app?.noctal.host else { return guest.using = nil }
    let (looks, look) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(2))
    let tell = Task { [weak guest] in
      var last: UsageReport?
      for await isAsked in looks {
        let now = await host.usage()
        guard let guest, !Task.isCancelled else { return }
        var before = last
        // The time alone is only news now and then.
        if !isAsked, let at = last?.at, now.at.timeIntervalSince(at) < 60 { before?.at = now.at }
        guard now != before else { continue }
        last = now
        guest.send(.usage(now))
      }
    }
    let pace = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(15))
        look.yield(false)
      }
    }
    let check = { (pause: TimeInterval) in
      host.askAboutUsage(after: pause) { look.yield(true) }
      look.yield(true)
    }
    guest.using = (check, AnyCancellable {
      pace.cancel()
      tell.cancel()
      look.finish()
    })
    check(300)
  }
  /// What is known already comes at once, because reading it again can take half a minute.
  private func history(for guest: Guest) async {
    guard let host = app?.noctal.host else { return }
    if let old = host.oldHistory { guest.send(.history(old)) }
    guest.send(.history(await host.history()))
  }
  /// Opens a chat where it belongs, or the folder it works in. Says why if there is nothing to open.
  private func show(_ id: String, folder: Bool) async -> String? {
    guard let app, ChatLink.isID(id) else { return "That chat isn’t on your Mac any more." }
    if folder {
      guard let place = await app.chats.place(of: id), FileManager.default.fileExists(atPath: place.path) else { return "The folder of that chat isn’t on your Mac any more." }
      return Machine.open(place) ? nil : "Your Mac couldn’t open that folder."
    }
    switch await app.chats.plan(of: id) {
    case .codex: return ChatLink.codex(id).map(Machine.open) == true ? nil : "Your Mac couldn’t open that chat. Is the ChatGPT app on it?"
    case .claude:
      // It opens Claude, where the chat is in the list.
      guard let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ChatLink.claudeApp) else { return "The Claude app isn’t on your Mac." }
      return Machine.open(claude) ? nil : "Your Mac couldn’t open Claude."
    case nil:
      guard let link = await app.noctal.host?.link(toWebChat: id) else { return "That chat isn’t on your Mac any more." }
      return Machine.open(link) ? nil : "Your Mac couldn’t open that chat."
    }
  }
  private func chats(_ search: String) async -> [ChatLine] {
    guard let app else { return [] }
    await app.chats.scan()
    async let web = app.noctal.host?.webChats(search, limit: 60) ?? []
    return await (app.chats.list(search, limit: 120) + web).sorted { $0.updated > $1.updated }
  }
  private func chat(_ id: String, summarized: Bool, for guest: Guest) async {
    guard let app else { return }
    guard var page = await app.chats.page(id) else { return guest.send(.trouble("That chat isn’t on your Mac any more.")) }
    let host = app.noctal.host
    if summarized {
      if let host {
        let (catchUp, problem) = await host.writeCatchUp(id)
        page.catchUp = catchUp
        // An older phone app only knows one text.
        page.summary = catchUp.map { [$0.done, $0.now, $0.next].filter { !$0.isEmpty }.joined(separator: "\n\n") } ?? problem
      } else {
        do { page.summary = try await app.chats.summary(of: id) } catch { page.summary = error.localizedDescription }
      }
    } else { page.catchUp = host?.catchUp(id) }
    guest.send(.chat(page))
  }
  /// The Mac itself: awake, asleep or locked. True when this was what the message is about.
  func tend(_ message: PhoneMessage, _ guest: Guest) -> Bool {
    guard let noctal = app?.noctal else { return false }
    func attempt(_ work: @escaping @MainActor () async throws -> Void) {
      Task { do { try await work() } catch { guest.send(.trouble(error.localizedDescription)) } }
    }
    switch message {
    case .care(let on): care(guest, on)
    case .awake(let rule): attempt { if let rule { try await noctal.keep(rule) } else { try await noctal.allow() } }
    case .longer: attempt { try await noctal.keep(.longer(noctal.rule)) }
    case .sleep: attempt { try await noctal.sleepNow() }
    case .noctal(let wish): noctal.tell(wish)
    case .lock: if !Machine.lock() { guest.send(.trouble("macOS didn’t lock your Mac.")) }
    case .flip(let id, let on): if let item = Self.switches.first(where: { $0.id == id }) { change { $0[keyPath: item.path] = on } }
    case .floors(let saver, let floor): change { ($0.lowPowerFloor, $0.endFloor) = (min(90, max(0, saver)), min(50, max(0, floor))) }
    case .usage(let on): usage(guest, on)
    case .checkUsage: guest.using?.check(30)
    case .glance(let on): followGlance(guest, on)
    case .chats(let search): Task { guest.send(.chats(search, await chats(String(search.prefix(200))))) }
    case .chat(let id, let summarized): Task { await chat(id, summarized: summarized, for: guest) }
    case .history: Task { await history(for: guest) }
    case .cost(let id): Task { if let host = noctal.host { guest.send(.cost(await host.cost(of: id))) } }
    case .apps: Task { if let host = noctal.host { guest.send(.apps(await host.apps())) } }
    case .show(let id, let folder): Task { if let problem = await show(id, folder: folder) { guest.send(.trouble(problem)) } }
    case .export(let part):
      Task {
        let box = guest.exports ?? ExportBox()
        guest.exports = box
        guest.send(.export(await box.take(part)))
      }
    default: return false
    }
    return true
  }
  /// A phone that woke the Mac keeps it awake, and a moment longer in case it comes right back.
  /// Whoever else knocks doesn't count, or a device that can't get in would keep the Mac awake for good.
  func holdAwake() {
    guard guests.values.allSatisfy({ $0.channel != .talk }) else {
      resting?.cancel()
      resting = nil
      return
    }
    guard resting == nil else { return }
    resting = Task { [weak self] in
      try? await Task.sleep(for: .seconds(30))
      guard !Task.isCancelled, let self else { return }
      self.resting = nil
      self.app?.noctal.hold(false)
    }
  }
}
