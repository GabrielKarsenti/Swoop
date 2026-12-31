import AppKit
import Combine
import Observation
import Policy

/// What Swoop is doing, for the menu bar, the Dock, the window and the phone. There is only this one, so
/// they never disagree.
@MainActor
@Observable
final class Now {
  struct Row: Equatable, Identifiable {
    var id = UUID()
    let symbol, title, detail: String
  }
  fileprivate(set) var doing = Doing.idle
  /// In a few words, such as “Opening Notes…”.
  fileprivate(set) var line = ""
  /// The same for the request alone. The line may be about something else that waits for the person.
  fileprivate(set) var progress = ""
  /// What the person asked for, and what is done of it.
  fileprivate(set) var request = ""
  fileprivate(set) var steps = [String]()
  fileprivate(set) var isBusy = false
  fileprivate(set) var isHeld = false
  fileprivate(set) var isPaused = false
  fileprivate(set) var queue = [String]()
  fileprivate(set) var isQueueHeld = false
  /// The shared post that is being read.
  fileprivate(set) var reading = ""
  fileprivate(set) var offered: Unfinished?
  /// What waits for the person in other apps, with where that is.
  fileprivate(set) var needs = [Row]()
  /// Windows, timers and requests for later.
  fileprivate(set) var waiting = [Row]()
  /// Until when the Mac stays awake.
  fileprivate(set) var awake = ""
  func use(_ doing: Doing, line: String, request: String, steps: [String], queue: [String], reading: String, needs: [Row] = [], waiting: [Row], awake: String) {
    self.needs = needs
    (self.doing, self.line, self.request, self.steps, self.queue) = (doing, line, request, steps, queue)
    (self.reading, self.waiting, self.awake, isBusy, progress) = (reading, waiting, awake, doing == .working, line)
  }
}

/// The paper plane with a sign for what Swoop is doing. The shapes differ, so it can be told without colors.
@MainActor
enum StateIcon {
  static func bar(_ doing: Doing, isPhone: Bool = false) -> NSImage {
    func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSImage? {
      NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
    let plane = symbol(isPhone ? "iphone.radiowaves.left.and.right" : doing == .idle ? "paperplane" : "paperplane.fill", 14, .regular) ?? NSImage()
    // Watching goes on for hours, so up there it is only the plane. The window and the Dock still show the eye.
    let sign = (doing == .watching ? nil : doing.sign).flatMap { symbol($0, doing == .working ? 11 : 9, .heavy) }
    let gap: CGFloat = sign == nil ? 0 : 2
    let image = NSImage(size: NSSize(width: ceil(plane.size.width + gap + (sign?.size.width ?? 0)), height: 18), flipped: false) { _ in
      plane.draw(in: NSRect(x: 0, y: (18 - plane.size.height) / 2, width: plane.size.width, height: plane.size.height))
      if let sign { sign.draw(in: NSRect(x: plane.size.width + gap, y: (18 - sign.size.height) / 2, width: sign.size.width, height: sign.size.height)) }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Swoop, " + doing.title.lowercased() + (isPhone ? ", in use by your iPhone or iPad" : "")
    return image
  }
  /// As in the window and on the phone.
  static func color(_ doing: Doing) -> NSColor { NSColor(Mood(doing).fill) }
  /// The app's own icon with the same sign in its corner. Nil means the plain one.
  static func dock(_ doing: Doing) -> NSImage? {
    guard let name = doing.sign, let sign = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 60, weight: .heavy).applying(.init(paletteColors: [.white])))
    else { return nil }
    let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    return NSImage(size: NSSize(width: 256, height: 256), flipped: false) { all in
      icon.draw(in: all)
      let disc = NSRect(x: 146, y: 6, width: 104, height: 104)
      NSColor.white.setFill()
      NSBezierPath(ovalIn: disc).fill()
      color(doing).setFill()
      NSBezierPath(ovalIn: disc.insetBy(dx: 7, dy: 7)).fill()
      let scale = min(56 / sign.size.width, 56 / sign.size.height)
      let size = NSSize(width: sign.size.width * scale, height: sign.size.height * scale)
      sign.draw(in: NSRect(x: disc.midX - size.width / 2, y: disc.midY - size.height / 2, width: size.width, height: size.height))
      return true
    }
  }
}

extension AppDelegate {
  static var unfinished: URL { own.appendingPathComponent("unfinished.json") }
  /// The person said to hold everything.
  var isPaused: Bool { overseer.isPaused }
  private var state: Doing {
    // One that is open from before doesn't hide that something else runs.
    let isOpen = !session.works && [.before, .next].contains(session.waitsFor)
    let asks = session.proposal != nil || session.pursuit?.question != nil || !overseer.needs.isEmpty || isOpen
    // Telling them when Claude or ChatGPT waits is on from the start, and many leave Keep Awake on for good. If those
    // counted, “Nothing running” would never show.
    let watches = overseer.tasks.contains { if case .alert = $0.job { false } else { true } } || !session.waiting.isEmpty || noctal.rule?.hasEnd == true
    // Between two requests in line there are a few seconds to read the first answer. Swoop isn't done then.
    let hasNext = !session.queue.isEmpty && !session.isQueueHeld
    // Something they ask for while everything rests still runs.
    return Doing(works: session.busy || inbox.stage != nil || session.soon == .before || hasNext, asks: asks, watches: watches, isPaused: session.isHeld || isPaused && !session.works)
  }

  /// Follows everything that can change what Swoop is doing.
  func followState() {
    stateWatch = session.objectWillChange.debounce(for: .milliseconds(120), scheduler: RunLoop.main).sink { [weak self] _ in
      MainActor.assumeIsolated { self?.showState() }
    }
    overseer.onChange = { [weak self] in self?.showState() }
    session.waiting.onChange = { [weak self] in self?.showState() }
    inbox.onStage = { [weak self] in self?.showState() }
    session.onBookmark = { [weak self] in self?.bookmark() }
    session.waiting.isPaused = { [weak self] in self?.isPaused == true }
    showState()
  }
  /// The menu bar, the Dock, the window and the phone.
  func showState() {
    session.bringBack()
    let doing = state
    let isPhone = phone?.calling == true || phone?.watching == true
    let was = now.doing
    if now.doing != doing { now.doing = doing }
    func set<T: Equatable>(_ path: ReferenceWritableKeyPath<Now, T>, _ value: T) { if now[keyPath: path] != value { now[keyPath: path] = value } }
    let runs = session.busy || session.proposal != nil
    set(\.isBusy, runs)
    set(\.isHeld, session.isHeld)
    set(\.isPaused, isPaused)
    set(\.request, runs ? (session.asker.isEmpty ? session.visit.map { $0.name + " asked for something" } ?? session.goal : session.asker + " asked: " + session.goal) : "")
    set(\.steps, runs ? session.completed : [])
    set(\.progress, runs ? session.proposal.map { "Waits for your yes: " + $0.title } ?? session.pursuit?.question ?? session.status : "")
    set(\.queue, session.queue)
    set(\.isQueueHeld, session.isQueueHeld)
    set(\.offered, session.offered)
    let needs = overseer.needs.sorted { $0.key < $1.key }
    if now.needs.map(\.detail) != needs.map(\.key) || now.needs.map(\.title) != needs.map(\.value) { now.needs = needs.map { .init(symbol: "hand.raised", title: $0.value, detail: $0.key) } }
    set(\.reading, inbox.stage.map { stage in stage.text + (inbox.list[stage.id].map { ": " + ($0.handle.isEmpty ? $0.link.from : "@" + $0.handle) } ?? "") } ?? "")
    set(\.waiting, rows)
    set(\.awake, noctal.rule?.story() ?? "")
    set(\.line, line(doing))
    guard let button = item?.button else { return }
    let words = showsBarWords && doing != .idle ? doing.title : ""
    let look = [doing.rawValue, isPhone ? "phone" : "", words].joined(separator: "/")
    if look != barLook {
      barLook = look
      item.length = NSStatusItem.variableLength
      button.image = StateIcon.bar(doing, isPhone: isPhone)
      button.title = words.isEmpty ? "" : " " + words
      button.imagePosition = words.isEmpty ? .imageOnly : .imageLeading
    }
    button.toolTip = "Swoop: " + doing.title + (now.line.isEmpty ? "" : ". " + now.line)
    if was != doing || dockLook != doing { showDock() }
    phone?.update()
    mark(session.works || session.typist != nil)
    bookmark()
    runNext()
  }
  /// Only while the window is open, since Swoop has no Dock icon otherwise.
  func showDock() {
    guard hub != nil, !checking else { return }
    dockLook = now.doing
    NSApp.applicationIconImage = StateIcon.dock(now.doing)
  }
  var showsBarWords: Bool {
    get { session.preferences.bool(forKey: "barWords") }
    set {
      session.preferences.set(newValue, forKey: "barWords")
      showState()
    }
  }
  private var rows: [Now.Row] {
    let watched = session.waiting.watched.map { item in
      let looks = session.waiting.vigils.first { $0.id == item.id }
      let state = looks == nil ? "Looks for its window" : looks?.isBlind == true ? "Can’t see it until you open it once" : looks?.looked.map { "Looked " + $0.formatted(.relative(presentation: .named)) } ?? "Watching"
      return Now.Row(
        id: item.id, symbol: "eye", title: (item.watch.always ? "Every time: " : "Tell you when: ") + item.watch.wish,
        detail: [item.watch.place, state, item.watch.then.map { "then " + $0 } ?? "", item.times > 0 ? "\(item.times) so far" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
    }
    return watched + session.waiting.items.map { .init(id: $0.id, symbol: $0.says ? "bell" : "clock", title: $0.text, detail: ($0.says ? "Reminder " : "Does this ") + Waiting.name($0.at)) }
  }
  private func line(_ doing: Doing) -> String {
    switch doing {
    case .asking:
      if let step = session.proposal { return "Waits for your yes: " + step.title }
      if let question = session.pursuit?.question { return question }
      // What a “go on” is for at this moment.
      switch session.works ? nil : session.waitsFor {
      case .before?: return session.offered?.story ?? ""
      case .next?: return "Say “go on” for the next one: " + (session.queue.first ?? "")
      default: return overseer.needs.values.sorted().first ?? ""
      }
    case .paused:
      if session.busy { return session.goal }
      // What is held needs a “go on” of its own.
      return "Only reminders and Keep Awake go on." + (session.isQueueHeld ? "" : session.queue.first.map { " After your “go on” comes: " + $0 } ?? "")
    case .working:
      if session.busy { return session.status }
      if session.soon == .before { return "Goes on where it was." }
      return inbox.stage != nil ? "Reads what you shared." : "Next: " + (session.queue.first ?? "")
    case .watching: return watchLine
    case .idle:
      let still = Standing.titles(overseer.tasks).first.map { "I still " + $0.prefix(1).lowercased() + $0.dropFirst() + "." }
      return [still, noctal.rule.map { "Your Mac stays awake " + $0.story() + "." }].compactMap { $0 }.joined(separator: " ")
    case .closed: return ""
    }
  }
  private var watchLine: String {
    var all = Standing.titles(overseer.tasks)
    let windows = session.waiting.watched.count
    let timers = session.waiting.items.count
    if windows > 0 { all.append(windows == 1 ? "Watches " + session.waiting.watched[0].watch.place : "Watches \(windows) windows") }
    if timers > 0 { all.append(timers == 1 ? "1 thing for later" : "\(timers) things for later") }
    if let rule = noctal.rule { all.append("Keeps your Mac awake " + rule.story()) }
    return all.prefix(3).joined(separator: " · ") + (all.count > 3 ? " · \(all.count - 3) more" : "")
  }

  // MARK: Pause, go on, next

  func pauseAll() {
    overseer.pause(true)
    if session.works { session.isHeld = true }
    session.ask(.rest, isQuestion: false)
    showState()
  }
  /// The end of “pause everything”. A request that waits for an answer of its own still does.
  func goOnAll() {
    overseer.pause(false)
    session.questions.close(.rest)
    session.isHeld = false
    inbox.check()
    session.waiting.tick()
    showState()
  }
  /// The button does what the word does, so it is for what Swoop waits for.
  func pressGoOn() {
    guard let about = session.about(.goOn) else { return }
    if about == .before { showWork() }
    let said = session.settle(.goOn, about, runs: session.works)
    // What they pressed it for goes from the bar, unless something else there is still for reading.
    if let said, !session.works, panel.isVisible, session.shown.isEmpty { (session.result, session.answered, session.lasting) = (said, false, false) }
    showState()
  }
  /// The next request in line, once the one before it is over and was seen.
  private func runNext() {
    guard !session.queue.isEmpty, !session.isQueueHeld, !isPaused, !session.works, !deciding, !closing else {
      // After a “stop” and a “go on” it counts anew.
      nextUp?.invalidate()
      nextUp = nil
      return
    }
    guard nextUp == nil else { return }
    nextUp = Timer.scheduledTimer(withTimeInterval: session.lasting && !session.unread.isEmpty ? 8 : session.failed || session.shown.isEmpty ? 1.5 : 6, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.nextUp = nil
        guard !self.session.queue.isEmpty, !self.session.isQueueHeld, !self.isPaused, !self.session.works, !self.closing else { return }
        guard self.session.typist == nil, self.session.pumping == nil, !self.pill.composing, !Self.locked, !self.deciding else { return self.runNext() }
        // A reminder that only just came up gets its time, and then stays in view next to the request.
        let unread = self.session.unread
        guard unread.isEmpty || Date().timeIntervalSince(self.session.announced) > 6 else { return self.runNext() }
        self.request(self.session.queue.removeFirst())
        if !unread.isEmpty { self.session.say(aside: unread, isNews: true) }
      }
    }
  }
  /// Says it now. A running task keeps what it shows.
  func tell(_ text: String) {
    if session.works || panel.isVisible && !session.shown.isEmpty {
      session.chime()
      session.say(aside: text)
    } else {
      session.waiting.onNews?(text, nil)
    }
  }

  // MARK: What the person said about it

  /// Brings what waits to the front: the Claude chat, ChatGPT or macOS's pop-up.
  @discardableResult
  func show(_ need: String? = nil) -> Bool {
    guard let key = need ?? overseer.nearest else { return false }
    switch Standing.Asker(rawValue: String(key.prefix { $0 != "/" })) {
    case .claude:
      // Claude's own link to the chats that wait.
      if let link = URL(string: "claude://code/needs-input"), NSWorkspace.shared.open(link) { return true }
      return NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first?.activate() == true
    case .chatgpt: return NSRunningApplication.runningApplications(withBundleIdentifier: overseer.chatGPT).first?.activate() == true
    case .mac: return NSRunningApplication.runningApplications(withBundleIdentifier: overseer.mac).first?.activate() == true
    case nil: return false
    }
  }
  /// Nil when it was about something else.
  func grant(_ wish: Standing.Wish) -> String? {
    switch wish {
    case .show:
      let need = overseer.nearest
      return need != nil && show(need) ? "Here it is." : nil
    case .pause:
      pauseAll()
      return "Paused everything. Say “go on” when I should."
    case .goOn:
      goOnAll()
      return "Going on."
    case .report: return report()
    case .alert(let askers):
      askers.forEach(overseer.alert)
      return "I’ll tell you when " + Standing.list(askers.map(\.title)) + (askers.count == 1 ? " waits" : " wait") + " for you. That goes on until you say “stop watching " + (askers.first?.title ?? "") + "”."
    case .end(let askers, let alerts):
      let ended = overseer.end(askers, alerts: alerts)
      guard !ended.isEmpty else { return nil }
      let (yes, told) = (ended.compactMap { if case .approve(let asker, _) = $0 { asker } else { nil } }, ended.compactMap { if case .alert(let asker) = $0 { asker } else { nil } })
      func waits(_ askers: [Standing.Asker]) -> String { Standing.list(askers.map(\.title)) + (askers.count == 1 ? " waits" : " wait") + " for you." }
      var said = [String]()
      if !yes.isEmpty { said.append("I no longer say yes for " + Standing.list(yes.map(\.title)) + ".") }
      let still = yes.filter(overseer.tells)
      if !still.isEmpty { said.append("I still tell you when " + waits(still)) }
      if !told.isEmpty { said.append("I no longer tell you when " + waits(told)) }
      return said.joined(separator: " ")
    case .brief(let askers):
      // Nobody presses Allow for Claude here, for however long.
      if askers == [.claude] { return grant(.approve([.claude], apps: [])) }
      return "I can’t stop that by myself after a while. Say “keep approving what " + (askers.contains(.chatgpt) ? "ChatGPT" : "my Mac") + " asks” now, and “stop approving” when it’s enough."
    case .approve(let askers, let names):
      var said = [String]()
      if askers.contains(.chatgpt) {
        overseer.approve(.chatgpt)
        said.append("I’ll say yes to what ChatGPT asks when I know it’s harmless: reading, building, testing and looking things up. Edits and everything else stay with you, and I’ll tell you when they come up. Say “stop approving” to end that.")
      }
      if askers.contains(.mac) {
        if Access.allows(.prompts) {
          let known = overseer.lastApps(.mac)
          let apps = !names.isEmpty ? names.map(appName) : known.isEmpty ? ["ChatGPT"] : known
          let bad = apps.filter(Self.isOffLimits)
          let good = apps.filter { !Self.isOffLimits($0) }
          if !good.isEmpty {
            overseer.approve(.mac, apps: good)
            said.append("I’ll press Allow when macOS asks whether " + Standing.list(good) + " may use files, your network, the data of other apps or notifications." + (names.isEmpty ? " You can add more apps on my Now page." : ""))
          }
          if !bad.isEmpty { said.append("Not for " + Standing.list(bad) + ".") }
        } else {
          said.append("For macOS, first turn on “Answer macOS’s own pop-ups” under Access in my menu.")
        }
      }
      if askers.contains(.claude) {
        overseer.alert(.claude)
        said.append("I don’t press Allow for Claude: that check on Claude is yours. I’ll tell you the moment it waits. To be asked less, pick another mode next to Claude’s message box.")
      }
      return said.joined(separator: " ")
    }
  }
  /// Apps nobody else says yes for.
  static func isOffLimits(_ name: String) -> Bool {
    Approval.isClosed(name) || ActionPolicy.holdsPasswords("", name: name)
  }
  private func appName(_ said: String) -> String {
    let wanted = Rules.normal(said)
    return NSWorkspace.shared.runningApplications.first { $0.activationPolicy == .regular && Rules.normal($0.localizedName ?? "") == wanted }?.localizedName
      ?? (wanted.hasPrefix("chat gpt") || wanted == "codex" ? "ChatGPT" : said.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " "))
  }
  func report() -> String {
    var lines = [String]()
    let about = session.waitsFor
    if isPaused { lines.append("Everything is paused." + (about == .rest ? " Say “go on” when I should." : "")) }
    if session.busy, session.works, !session.goal.isEmpty, session.pursuit != nil || !session.completed.isEmpty { lines.append("Working on: " + session.goal) }
    if let step = session.proposal { lines.append("Waiting for your yes: " + step.title) }
    if let old = session.offered { lines.append(about == .before ? old.story : "Still open from before: " + old.words) }
    lines += session.queue.map { "Next: " + $0 }
    if about == .next { lines.append("Say “go on” for the next one.") }
    lines += overseer.needs.values.sorted()
    lines += Standing.titles(overseer.tasks)
    lines += rows.map { $0.title + " (" + $0.detail + ")" }
    if let stage = inbox.stage { lines.append("Reading what you shared: " + stage.text) }
    if let rule = noctal.rule { lines.append("Keeping your Mac awake " + rule.story()) }
    return lines.isEmpty ? "Nothing right now. I’m open and wait for you." : lines.joined(separator: "\n")
  }

  // MARK: Going on after a restart

  /// Says on the disk that Swoop is in the middle of something, so that nothing replaces the app now. Only that much, since
  /// what it is may be private. The number tells it from one that a crash left behind.
  func mark(_ works: Bool) {
    guard !Self.isTrial, !checking, !closing, works != isMarked else { return }
    isMarked = works
    let file = Self.own.appendingPathComponent("working")
    if works { try? Data("\(getpid())\n".utf8).write(to: file, options: .atomic) } else { try? FileManager.default.removeItem(at: file) }
  }
  /// Written at every step, so it is also there after a crash.
  func bookmark() {
    guard !Self.isTrial, !checking, !closing else { return }
    let file = Self.unfinished
    var found = session.unfinished
    // What was kept from before stays until the person said what to do with it, also when others are in line.
    let isOffer = session.offered != nil && found?.words.isEmpty != false
    if isOffer, var old = session.offered {
      old.next = session.queue.filter(Unfinished.mayKeep)
      if session.isQueueHeld, !old.next.isEmpty { old.isHeld = true }
      found = old
    }
    guard var new = found else {
      if marked != nil { try? FileManager.default.removeItem(at: file) }
      marked = nil
      return
    }
    if !isOffer { (new.tries, new.open) = (tries, session.offered.map { [$0] }) }
    if var old = marked {
      let age = Date().timeIntervalSince(old.saved)
      old.saved = new.saved
      if old == new, age < 60 || session.offered != nil { return }
    }
    marked = new
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(new) else { return }
    try? data.write(to: file, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }
  /// Only one can wait for a “go on”, and the newer one counts. One that never began can simply come after it. Says so.
  func makeRoom(for old: Unfinished) -> String {
    guard old.done.isEmpty, old.risky == nil, !old.isWeighty, !old.isChat else { return "I no longer keep " + Asks.name(old.words) + " from before. Ask again if you still want it." }
    session.queue.insert(old.words, at: 0)
    session.isQueueHeld = true
    return Asks.after(old.words)
  }
  /// Goes on with what Swoop was in the middle of when it closed, or asks first when that is a while ago.
  func resume() {
    let file = Self.unfinished
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let data = try? Data(contentsOf: file), let old = try? decoder.decode(Unfinished.self, from: data) else { return }
    marked = old
    guard old.fate(at: Date()) != .forget else { return bookmark() }
    session.queue = old.next
    // Until the Mac can be used, it is only kept.
    session.offered = old.words.isEmpty ? nil : old
    guard !old.words.isEmpty else {
      session.isQueueHeld = !old.next.isEmpty && old.fate(at: Date()) == .ask
      if session.isQueueHeld { session.waiting.onNews?(session.asks.adding(.next, to: "Swoop closed while this was still in line."), nil) }
      return showState()
    }
    let goesOn = old.fate(at: Date()) == .goOn && old.tries < 2 && !isPaused
    deciding = true
    session.resuming = !Self.locked && goesOn
    // What came after it may need it. New requests don't wait for that.
    session.isQueueHeld = !old.next.isEmpty && !goesOn
    showState()
    Task {
      defer {
        (session.resuming, deciding) = (false, false)
        showState()
      }
      try? await Task.sleep(for: .seconds(2))
      while Self.locked || pill.composing { try? await Task.sleep(for: .seconds(1)) }
      // They said already what to do with it.
      guard let left = session.offered, left.words == old.words, left.began == old.began else { return }
      // They were faster, or stopped something in that moment. Then it asks, once nothing else is going on.
      guard !session.works, left.fate(at: Date()) == .goOn, old.tries < 2, !isPaused else {
        if !session.queue.isEmpty { session.isQueueHeld = true }
        session.resuming = false
        session.offered?.open = nil
        session.waiting.onNews?(([left.story] + (left.open ?? []).map(makeRoom)).joined(separator: "\n\n"), nil)
        return
      }
      tries = old.tries + 1
      overseer.note(.resumed, "Went on after a restart", String(old.words.prefix(140)))
      // Something may have come up meanwhile. A request that is late still waits for its own “go on”, and what
      // nobody has read yet is shown next to this one.
      let isHeld = session.isQueueHeld
      let unread = session.unread
      present()
      session.goOn(old)
      if isHeld, !session.queue.isEmpty { session.isQueueHeld = true }
      if !unread.isEmpty { session.say(aside: unread, isNews: true) }
      (session.resuming, deciding) = (false, false)
      // Once it is over, the next restart starts counting again.
      while session.works { try? await Task.sleep(for: .seconds(1)) }
      tries = 0
    }
  }
}
