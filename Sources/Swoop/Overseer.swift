import AppKit
import Observation
import Policy

/// Keeps doing what the person set up once: it says when Claude or ChatGPT waits for them, and it presses
/// the one-time yes on harmless questions. It has nothing to do with the request Swoop works on, so both
/// go on at the same time, and it is all still there after a restart.
///
/// Claude's own questions are never answered here. They are the person's check on Claude. Their controls note has no
/// line for that either.
@MainActor
@Observable
final class Overseer {
  struct Event: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case approved, left, told, watched, resumed, finished, began }
    var id = UUID()
    var at: Date
    var kind: Kind
    var text: String
    var detail = ""
  }
  private struct Saved: Codable {
    var tasks = [Standing]()
    var events = [Event]()
    var isPaused = false
  }
  private(set) var tasks = [Standing]()
  /// What happened lately, newest first.
  private(set) var events = [Event]()
  private(set) var isPaused = false
  /// What waits for the person right now, for each place that asks.
  private(set) var needs = [String: String]()
  /// Whether ChatGPT's window can be read.
  private(set) var sight = Asking.Sight.none
  @ObservationIgnored private var blind: Double?
  /// Something the person should hear about.
  @ObservationIgnored var onNews: (String) -> Void = { _ in }
  @ObservationIgnored var onChange: () -> Void = {}
  @ObservationIgnored var isLocked: () -> Bool = { false }
  /// The screen is dark or locked, so nobody would see what Swoop says.
  @ObservationIgnored var isUnseen: () -> Bool = { false }
  /// The app the person is looking at.
  @ObservationIgnored var front: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
  /// For tests: a stand-in for ChatGPT, and where Claude's files are.
  @ObservationIgnored var chatGPT = "com.openai.codex"
  @ObservationIgnored var mac = Asking.asker
  /// Only this one of several copies of the app.
  @ObservationIgnored var only: pid_t?
  @ObservationIgnored var claude = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/sessions", isDirectory: true)
  @ObservationIgnored private let file: URL?
  @ObservationIgnored private var loop: Task<Void, Never>?
  /// When each question was first seen, what became of it and how often it was pressed.
  @ObservationIgnored private var seen = [String: (since: Double, told: Bool, presses: Int)]()
  @ObservationIgnored private var pressed = [Standing.Asker: [Double]]()
  /// The apps the person had picked when it stopped by itself, for when they say that it should go on.
  @ObservationIgnored private var stopped = [Standing.Asker: [String]]()
  /// What they were told about last.
  @ObservationIgnored private var latest: String?
  @ObservationIgnored private var beats = 0
  /// The pop-ups of macOS that get a yes for any app, from the person's controls note. It goes with full access.
  @ObservationIgnored var grants = Controls.Pops() { didSet { if grants != oldValue { start() } } }
  /// There were too many pop-ups, so those ticks go off again.
  @ObservationIgnored var onFlood: () -> Void = {}
  /// Pop-ups that came while Claude or ChatGPT had Swoop do something. Those stay with the person.
  @ObservationIgnored private var visited = [String: Double]()
  /// So long after it, a new pop-up can still be because of it.
  @ObservationIgnored var after = 20.0
  static let limit = 40

  init(_ file: URL?, starts: [Standing] = []) {
    self.file = file
    guard let file else { return }
    guard let data = try? Data(contentsOf: file) else {
      tasks = starts
      return
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    if let saved = try? decoder.decode(Saved.self, from: data) {
      (tasks, events, isPaused) = (saved.tasks, saved.events, saved.isPaused)
    } else {
      try? FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("broken.json"))
    }
  }
  private func changed() {
    if let file {
      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = .iso8601
      if let data = try? encoder.encode(Saved(tasks: tasks, events: events, isPaused: isPaused)) {
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      }
    }
    start()
    onChange()
  }
  func use(_ tasks: [Standing], _ events: [Event], needs: [String: String] = [:]) { (self.tasks, self.events, self.needs) = (tasks, events, needs) }

  // MARK: What the person set up

  func apps(_ asker: Standing.Asker) -> [String]? {
    for task in tasks { if case .approve(asker, let apps) = task.job { return apps } }
    return nil
  }
  /// The same after it stopped by itself because there were too many questions.
  func lastApps(_ asker: Standing.Asker) -> [String] { apps(asker) ?? stopped[asker] ?? [] }
  func tells(_ asker: Standing.Asker) -> Bool { tasks.contains { $0.job == .alert(asker) } }
  /// What “take me there” is about: what Swoop said last, as long as that still waits.
  var nearest: String? { latest.flatMap { needs[$0] == nil ? nil : $0 } ?? needs.keys.sorted().first }
  func alert(_ asker: Standing.Asker) {
    guard !tells(asker) else { return }
    tasks.append(Standing(.alert(asker), at: Date()))
    changed()
  }
  /// Never for Claude. There is no way to set that up.
  func approve(_ asker: Standing.Asker, apps new: [String] = []) {
    guard asker != .claude else { return alert(.claude) }
    let before = apps(asker)
    let old = before ?? stopped[asker] ?? []
    stopped[asker] = nil
    let all = old + new.filter { name in !old.contains { Rules.normal($0) == Rules.normal(name) } }
    tasks.removeAll { if case .approve(asker, _) = $0.job { true } else { false } }
    tasks.append(Standing(.approve(asker, apps: all), at: Date()))
    // Somebody who never meant to switch this on finds it here.
    if before != all { note(.began, "Says yes for " + asker.title + " now", Standing.list(all)) }
    changed()
  }
  /// No longer for this app. For macOS the last one ends all of it, since then nothing is left to approve.
  func leave(_ asker: Standing.Asker, app name: String) {
    guard let n = tasks.firstIndex(where: { if case .approve(asker, _) = $0.job { true } else { false } }), case .approve(_, let apps) = tasks[n].job else { return }
    let rest = apps.filter { $0 != name }
    if rest.isEmpty, asker == .mac { tasks.remove(at: n) } else { tasks[n].job = .approve(asker, apps: rest) }
    changed()
  }
  func end(_ id: UUID) {
    tasks.removeAll { $0.id == id }
    changed()
  }
  /// No longer says yes for these, or for any of them when it is nil. With `alerts` it no longer tells when they wait
  /// either. Returns what that ended.
  @discardableResult
  func end(_ askers: [Standing.Asker]?, alerts: Bool) -> [Standing.Job] {
    let ended = tasks.map(\.job).filter { job in
      switch job {
      case .approve(let asker, _): return askers?.contains(asker) != false
      case .alert(let asker): return alerts && askers?.contains(asker) == true
      case .watch: return false
      }
    }
    guard !ended.isEmpty else { return [] }
    tasks.removeAll { ended.contains($0.job) }
    changed()
    return ended
  }
  func pause(_ on: Bool) {
    guard on != isPaused else { return }
    isPaused = on
    changed()
  }
  func note(_ kind: Event.Kind, _ text: String, _ detail: String = "") {
    // This list is on the disk.
    let (text, detail) = (ActionPolicy.secret(text) ? "Something with a password or a code in it" : text, ActionPolicy.secret(detail) ? "" : detail)
    events.insert(Event(at: Date(), kind: kind, text: text, detail: detail), at: 0)
    if events.count > 200 { events.removeLast(events.count - 200) }
    changed()
  }
  func forgetEvents() {
    events = []
    changed()
  }
  private func did(_ job: (Standing.Job) -> Bool) {
    guard let n = tasks.firstIndex(where: { job($0.job) }) else { return }
    tasks[n].times += 1
    tasks[n].last = Date()
  }

  // MARK: Looking

  func start() {
    let works = (!tasks.isEmpty || !grants.kinds.isEmpty) && !isPaused
    if !works {
      loop?.cancel()
      loop = nil
      if !needs.isEmpty { needs = [:] }
      (sight, blind) = (.none, nil)
      return
    }
    guard loop == nil else { return }
    loop = Task { [weak self] in
      while !Task.isCancelled {
        await self?.look()
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }
  func stop() {
    loop?.cancel()
    loop = nil
  }
  func look() async {
    beats += 1
    var open = [String: String]()
    if tells(.claude) { open.merge(await lookAtClaude()) { $1 } }
    if tells(.chatgpt) || apps(.chatgpt) != nil {
      let (bundle, only) = (chatGPT, only)
      let (found, new) = await Task.detached(priority: .utility) { Asking.chatGPT(bundle, only: only) }.value
      // They may have said “pause everything” or “stop approving” just now.
      guard !Task.isCancelled, !isPaused else { return }
      for one in found { if let story = judge(one, .chatgpt) { open["chatgpt/\(one.key)"] = story } }
      if sight != new { sight = new }
      // Somebody who counts on it has to know that nobody is watching. Opening it once is enough.
      let now = ProcessInfo.processInfo.systemUptime
      blind = new == .covered ? blind ?? now : nil
      if let blind, now - blind > 12 { open["chatgpt/window"] = "I can’t see ChatGPT’s window while it’s covered. Open it once, and I’ll keep watching it from then on." }
    }
    if tells(.mac) || apps(.mac) != nil || !grants.kinds.isEmpty, !isLocked() {
      let bundle = mac
      let found = await Task.detached(priority: .utility) { Asking.mac(bundle) }.value
      guard !Task.isCancelled, !isPaused else { return }
      for one in found { if let story = judge(one, .mac) { open["mac/\(one.key)"] = story } }
    }
    guard !Task.isCancelled else { return }
    // Whatever was answered or closed may be asked again later, and is new then.
    let now = ProcessInfo.processInfo.systemUptime
    for key in Array(seen.keys) where open[key] == nil && now - (seen[key]?.since ?? 0) > 6 {
      seen[key] = nil
    }
    // A pop-up that came up because of Claude or ChatGPT stays with the person for as long as it is there, also when
    // one look misses it.
    for (key, last) in visited where now - last > 30 { visited[key] = nil }
    for (key, story) in open { tell(key, story) }
    if needs != open {
      needs = open
      onChange()
    }
  }
  /// Once for each question, and not while the person is looking at it anyway.
  private func tell(_ key: String, _ story: String) {
    let now = ProcessInfo.processInfo.systemUptime
    let entry = seen[key] ?? (now, false, 0)
    seen[key] = entry
    guard !entry.told else { return }
    let asker = Standing.Asker(rawValue: String(key.prefix { $0 != "/" }))
    let front = front()
    let isInFront = asker == .claude ? front == "com.anthropic.claudefordesktop" : asker == .chatgpt ? front == chatGPT : false
    guard now - entry.since > (isInFront ? 20 : 3.5) else { return }
    // On a dark or locked screen nobody sees it. What is still open when they come back is told then, and what was
    // answered in the meantime, from their phone for example, never is.
    guard !isUnseen() else { return }
    seen[key]?.told = true
    guard let asker, tells(asker) || apps(asker) != nil else { return }
    did { $0 == .alert(asker) }
    latest = key
    note(.told, story)
    onNews(story)
  }
  private func lookAtClaude() async -> [String: String] {
    let folder = claude
    let waits = await Task.detached(priority: .utility) {
      ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
        .compactMap { (try? Data(contentsOf: $0)).flatMap(Agents.wait) }.filter { kill($0.pid, 0) == 0 }
    }.value
    return Dictionary(waits.map { ("claude/" + $0.id + "/\(Int($0.since))", $0.story) }) { $1 }
  }

  // MARK: Saying yes

  /// Presses yes when the person set that up and it is harmless. Otherwise it returns what to tell them.
  private func judge(_ found: Asking.Found, _ asker: Standing.Asker) -> String? {
    // What the person is told also goes to the phone and into a call, so it is only the question. The command itself
    // may have a password in it.
    let topic = Approval.topic(found.question)
    let key = asker.rawValue + "/\(found.key)"
    let now = ProcessInfo.processInfo.systemUptime
    let entry = seen[key] ?? (now, false, 0)
    seen[key] = entry
    let plain = asker.title + " asks: “" + topic + "”."
    let wide = asker == .mac ? granted(found.question, key) : nil
    guard let allowed = apps(asker) ?? (wide == nil ? nil : []) else { return asker != .mac || tells(.mac) ? plain : nil }
    let button: Int?
    var why: String?
    if let wide {
      button = wide.button
    } else if asker == .mac {
      let pop = Approval.pop(found.question)
      func isPicked(_ name: String) -> Bool { !AppDelegate.isOffLimits(name) && Standing.picks(allowed, name) }
      // To control another app, both of them have to be picked.
      let fits = pop.map { isPicked($0.app) && ($0.target.map(isPicked) ?? ($0.kind != .control)) } ?? false
      // macOS shows it on top of everything already, so there is nothing to tell unless they asked for that.
      guard fits, Access.allows(.prompts) else { return tells(.mac) ? plain : nil }
      button = Approval.yes(toPop: found.question)
    } else if let use = Approval.use(found.question) {
      // Whole apps only when the person picked them.
      let fits = Standing.picks(allowed, use.app) && !AppDelegate.isOffLimits(use.app)
      (button, why) = (use.button, fits ? Approval.danger(found.question) : "it would use " + use.app + " for the whole chat")
    } else {
      button = Approval.yes(found.question)
      why = Approval.risk(found.question)
    }
    guard let button, why == nil else {
      if entry.presses == 0, !entry.told {
        // Written down once, when the person is told.
        return asker.title + " asks something I leave to you" + (why.map { ", because " + $0 } ?? "") + ": “" + topic + "”."
      }
      return plain
    }
    guard entry.presses < 3 else { return plain + " Pressing its button didn’t work." }
    pressed[asker]?.removeAll { now - $0 > 600 }
    guard pressed[asker, default: []].count < Self.limit else {
      // It counts from the start when they want it to go on.
      pressed[asker] = []
      if apps(asker) != nil { stopped[asker] = allowed }
      if wide != nil {
        grants = .init()
        onFlood()
        note(.left, "Stopped saying yes to macOS’s pop-ups", "There were \(Self.limit) in ten minutes.")
        onNews("There were \(Self.limit) pop-ups from macOS in ten minutes, so I stopped saying yes to them and unticked them in " + Controls.name + ".")
        return tells(.mac) ? plain : nil
      }
      tasks.removeAll { if case .approve(asker, _) = $0.job { true } else { false } }
      note(.left, "Stopped approving for " + asker.title, "It asked \(Self.limit) times in ten minutes.")
      onNews(asker.title + " asked \(Self.limit) times in ten minutes, so I stopped approving. Say “keep approving what " + asker.title + " asks” when I should go on.")
      return plain
    }
    guard Asking.press(button, of: found) else { return entry.presses > 0 ? plain : nil }
    seen[key]?.presses += 1
    pressed[asker, default: []].append(now)
    if entry.presses == 0 {
      did { if case .approve(asker, _) = $0 { true } else { false } }
      note(.approved, "Approved for " + (asker == .mac ? (wide?.pop ?? Approval.pop(found.question)).map { $0.app + ": " + $0.kind.title } ?? "macOS" : asker.title), asker == .mac ? "" : Approval.gist(found.question))
    }
    return nil
  }
  /// What the person's controls note says yes to, for any app. Never while Claude or ChatGPT has Swoop do something,
  /// trusted or not, so neither can get an app its rights this way.
  private func granted(_ question: Approval.Question, _ key: String) -> (pop: Approval.Pop, button: Int)? {
    if visited[key] != nil || Visitor.isNear(within: after) { visited[key] = ProcessInfo.processInfo.systemUptime }
    guard FullAccess.isOn, visited[key] == nil, let pop = Approval.wide(question), grants.kinds.contains(pop.kind),
      !AppDelegate.isOffLimits(pop.app), pop.target.map(AppDelegate.isOffLimits) != true, let button = Approval.yes(toWide: question, always: grants.always)
    else { return nil }
    return (pop, button)
  }
}
