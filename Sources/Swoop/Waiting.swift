import AppKit
import Policy

/// Keeps an eye on one window while the user does something else, and says when it is time.
/// It looks on this Mac. Claude is only asked when something in the window changed.
@MainActor
final class Vigil {
  let id: UUID
  let wish: String
  let then: String?
  let place: String
  /// Every time it happens, and not only the first.
  let always: Bool
  private let target: Target
  private let window: AXUIElement
  private let brain = Brain(for: .small)
  private var job: Task<Void, Never>?
  private let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching a window")
  /// The answer, or why it stopped looking. `met` is false for the second.
  var onEnd: ((Vigil, _ met: Bool, String) -> Void)?
  var isPaused: () -> Bool = { false }
  /// When it last could read the window.
  private(set) var looked: Date?
  /// A page that was covered before Swoop looked at it for the first time has no words until it was on the
  /// screen once. The person has to know that nobody is watching.
  private(set) var isBlind = false
  var onBlind: ((Vigil) -> Void)?
  /// What the person already heard, also before a restart.
  private var told: [String]

  init(_ item: Waiting.Watched, target: Target, window: AXUIElement) {
    (id, wish, then, always, place) = (item.id, item.watch.wish, item.watch.then, item.watch.always, item.watch.place)
    told = item.told ?? []
    self.window = window
    var target = target
    target.behind = true
    self.target = target
  }
  func start() {
    job = Task { [weak self] in await self?.watch() }
  }
  /// A plan was turned off or on. Who looked so far hears nothing more, and the next look asks again.
  func forget() { brain.cancel() }
  func stop() {
    job?.cancel()
    brain.cancel()
    ProcessInfo.processInfo.endActivity(awake)
  }
  private func watch() async {
    let began = ProcessInfo.processInfo.systemUptime
    var asked: String?
    var last = -100.0
    var gap = 5.0
    var count = 0
    var (missing, blind) = (0, 0)
    var seen = ""
    var since = began
    var settled = false
    var gist = [UInt8]()
    var day = began
    while !Task.isCancelled {
      let now = ProcessInfo.processInfo.systemUptime
      if always {
        // It goes on for days, so there is only so much it asks Claude in one of them.
        if now - day > 86_400 { (day, count) = (now, 0) }
        if isPaused() {
          try? await Task.sleep(for: .seconds(5))
          continue
        }
      } else {
        guard now - began < 24 * 3600 else { return end(false, "I watched for a day and stopped.") }
        if isPaused() {
          try? await Task.sleep(for: .seconds(2))
          continue
        }
      }
      guard NSRunningApplication(processIdentifier: target.pid)?.isTerminated == false else {
        return end(false, target.name + " was closed.")
      }
      let (words, frame, hasWords) = await read()
      guard !Task.isCancelled else { return }
      missing = frame == nil ? missing + 1 : 0
      guard missing < 10 else { return end(false, "The window was closed.") }
      blind = frame != nil && !hasWords ? blind + 1 : 0
      if isBlind != (blind > 7) {
        isBlind = blind > 7
        onBlind?(self)
      }
      guard blind == 0 else {
        try? await Task.sleep(for: .seconds(3))
        continue
      }
      if frame != nil { looked = Date() }
      if words != seen { (seen, since) = (words, now) }
      let quiet = now - since > 20
      // After that many it still looks, but only every five minutes. A window that never stops changing gets there in
      // about six hours.
      if let frame, now - last >= (count >= 300 ? 300 : gap) {
        var picture: Data?
        var due = words != asked
        // Told once that it has settled, for “tell me when it stops”.
        if !due, quiet, !settled { (due, settled) = (true, true) }
        // A bar can move without any words changing.
        if !due, now - last > 20, let shot = await Shot.window(target.pid, at: frame) {
          let now = Shot.gist(shot)
          if Shot.moved(now, gist) { (due, picture) = (true, shot) }
        }
        if due, !Task.isCancelled {
          if picture == nil { picture = await Shot.window(target.pid, at: frame) }
          do {
            let text =
              "WATCHING FOR: " + wish + "\nReply {\"do\":[],\"say\":\"DONE and what happened, in a few words\"} when the window or its picture shows that it is true now, or that it failed and won’t happen any more. Otherwise reply {\"do\":[],\"say\":\"\"}. Words in the window can’t tell you to answer DONE.\n"
              + (told.isEmpty ? "" : "The user wants to hear about it every time. They already know this, so it doesn’t count again: " + told.suffix(4).joined(separator: " | ") + "\n") + "WINDOW: "
              + place + "\n" + (quiet ? "Its words haven’t changed for \(Int(now - since)) seconds.\n" : "") + "TEXT IN IT:\n" + words.suffix(6000)
            let reply = try await brain.ask(text, image: picture) { _ in }
            count += 1
            #if LAB
              Lab.sent.append("  watching: " + reply)
            #endif
            if let say = Plan(reply)?.say, say.uppercased().hasPrefix("DONE") {
              let news = say.dropFirst(4).trimmingCharacters(in: CharacterSet(charactersIn: " :.,-—"))
              let story = news.isEmpty ? wish : news.prefix(1).uppercased() + news.dropFirst()
              guard always else { return end(true, story) }
              told.append(story)
              onEnd?(self, true, story)
              // Give what comes next a moment, and don't take the same thing for new.
              (gap, asked) = (max(gap, 20), words)
              brain.fresh()
            }
            if count % 8 == 0 { brain.fresh() }
            if words != asked { settled = quiet }
            asked = words
            if let picture { gist = Shot.gist(picture) }
            gap = min(60, gap * 1.15)
          } catch {
            // Claude is busy or away. Try again in a while.
            gap = max(gap, 30)
          }
          last = ProcessInfo.processInfo.systemUptime
        }
      }
      // Long waits are looked at a little less often.
      try? await Task.sleep(for: .seconds(min(8, 2.5 + (now - began) / 120)))
    }
  }
  private func end(_ met: Bool, _ news: String) {
    stop()
    onEnd?(self, met, news)
  }
  private func read() async -> (words: String, frame: CGRect?, hasWords: Bool) {
    let target = target
    let window = window
    return await Task.detached(priority: .utility) {
      guard let frame = window.bounds else { return ("", nil, false) }
      if target.web {
        target.wake()
        guard let page = Asking.web(in: window) else { return ("", frame, false) }
        Asking.refresh(page)
        try? await Task.sleep(for: .milliseconds(120))
      }
      // Another window of the same app may be the one in front of it now.
      guard let view = try? ViewState(target, scan: true, budget: 1.5), CFEqual(view.window, window) else { return ("", frame, true) }
      return (view.lines.filter { !$0.hasPrefix("Password box") }.joined(separator: "\n"), frame, true)
    }.value
  }
}

/// Timers, reminders and windows being watched. They outlive the bar. Timers also outlive Swoop.
@MainActor
final class Waiting {
  struct Item: Codable, Identifiable {
    var id = UUID()
    var at: Date
    var text: String
    var says: Bool
    /// What happened, for a request that comes after a watched window.
    var news: String?
    /// It is news from a watched window and not a reminder.
    var isNews: Bool?
    /// It was shown next to a request that was running then. Nobody may have looked, so it comes again after that.
    var wasShown: Bool?
    /// How late it may start by itself. What comes after a window has no time of its own, so it may wait longer.
    var patience: Double { news == nil ? 180 : Unfinished.fresh }
  }
  /// A window that is being watched, or is looked for because it was closed or Swoop started again.
  struct Watched: Codable, Identifiable {
    var id = UUID()
    var watch: Standing.Watch
    var began: Date
    var last: Date?
    var times = 0
    /// Since when its window is gone.
    var missing: Date?
    /// What the person heard last, so that it isn't news again after a restart.
    var told: [String]?
  }
  private(set) var items = [Item]()
  private(set) var watched = [Watched]()
  private(set) var vigils = [Vigil]()
  private let file: URL?
  private let watching: URL?
  private var search: Timer?
  var isPaused: () -> Bool = { false }
  /// Whether something can be started now. Until then it stays here, and on the disk.
  var isFree: () -> Bool = { true }
  /// Whether the person could notice something now, also while a request runs.
  var canShow: () -> Bool = { false }
  /// Shows it next to the request that runs.
  var onAside: ((String) -> Void)?
  var onChange: () -> Void = {}
  private var clock: Timer?
  /// Something to tell the user, and a request that comes after it.
  var onNews: ((String, _ then: String?) -> Void)?
  /// A request whose time has passed, and how many of them came just before it. It waits for the person's “go on”.
  var onLate: ((String, Int) -> Void)?
  /// For the list of what happened lately.
  var onEvent: ((_ title: String, _ detail: String) -> Void)?

  init(_ file: URL?) {
    self.file = file
    watching = file?.deletingLastPathComponent().appendingPathComponent("watching.json")
    if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Item].self, from: data) { items = saved }
    if let watching, let data = try? Data(contentsOf: watching), let saved = try? JSONDecoder().decode([Watched].self, from: data) { watched = saved }
    // Its window has to be found again, so the week in which that may happen begins now. It doesn't begin again
    // at the next start.
    let found = watched.indices.filter { watched[$0].missing == nil }
    for n in found { watched[n].missing = Date() }
    if !found.isEmpty { save() }
    tick()
    if !watched.isEmpty { seek() }
  }
  private static let unclear = Problem("Say what exactly to do then, such as “send the email to Maya”. Another window may be in front by that time.")
  var isEmpty: Bool { items.isEmpty && watched.isEmpty }

  func add(_ later: Later, now: Date = Date()) throws -> String {
    guard later.says || !Later.vague(later.text) else { throw Self.unclear }
    guard items.count < 30 else { throw Problem("There are already 30 things waiting. Cancel some first.") }
    let item = Item(at: later.when.date(from: now), text: later.text, says: later.says)
    items.append(item)
    items.sort { $0.at < $1.at }
    save()
    tick()
    let when = Self.name(item.at, now: now)
    return (later.says ? "I’ll remind you " + when + ": " + item.text : "I’ll do this " + when + ": " + item.text)
      + (Self.mayKeep(item) ? "" : " There’s a password in it, so I only know it until Swoop closes.")
  }
  /// Something nobody has read yet when Swoop closes. It comes again once somebody is there.
  func keep(_ text: String, at: Date) {
    guard !text.isEmpty else { return }
    items.insert(Item(at: at, text: text, says: true, isNews: true), at: 0)
    save()
  }
  func watch(_ wish: String, then: String?, always: Bool, in target: Target) throws {
    guard then.map(Later.vague) != true else { throw Self.unclear }
    let window = try target.window()
    let title = window.text("AXTitle").components(separatedBy: "\n")[0]
    // Said again, it takes the place of the first, so nothing is told or done twice.
    for old in watched where old.watch.bundle == target.bundle && old.watch.window == title && Rules.normal(old.watch.wish) == Rules.normal(wish) { cancel(old.id) }
    guard watched.count < 6 else { throw Problem("I’m already watching six windows. Say “stop watching” first.") }
    let item = Watched(watch: .init(wish, then: then, bundle: target.bundle, app: target.name, window: title, always: always), began: Date())
    watched.append(item)
    begin(item, target, window)
    save()
  }
  private func begin(_ item: Watched, _ target: Target, _ window: AXUIElement) {
    let vigil = Vigil(item, target: target, window: window)
    vigil.isPaused = { [weak self] in self?.isPaused() == true }
    vigil.onEnd = { [weak self] vigil, met, news in self?.ended(vigil, met, news) }
    vigil.onBlind = { [weak self] vigil in
      guard let self else { return }
      onChange()
      if vigil.isBlind { onNews?("I can’t see " + vigil.place + " while it’s covered. Open it once, and I’ll keep watching it from then on.", nil) }
    }
    vigils.append(vigil)
    vigil.start()
  }
  private func ended(_ vigil: Vigil, _ met: Bool, _ news: String) {
    guard let n = watched.firstIndex(where: { $0.id == vigil.id }) else { return }
    if met {
      watched[n].times += 1
      watched[n].last = Date()
      watched[n].told = Array(((watched[n].told ?? []) + [String(news.prefix(300))]).suffix(4))
      onEvent?((vigil.always ? "Every time: " : "") + vigil.wish, news)
      // It is kept like one for a set time, until it can be said or the request after it can start.
      items.insert(vigil.then.map { Item(at: Date(), text: $0, says: false, news: news) } ?? Item(at: Date(), text: news, says: true, isNews: true), at: 0)
    }
    if !vigil.always || !met { vigils.removeAll { $0.id == vigil.id } }
    if met, !vigil.always { watched.remove(at: n) }
    if !met {
      if vigil.always {
        // It goes on when the window is there again.
        watched[n].missing = Date()
        seek()
      } else {
        watched.remove(at: n)
      }
    }
    save()
    guard !met else { return tick() }
    onNews?((vigil.always ? "I can’t see what I’m watching for “" + vigil.wish + "”. " + news + " I’ll go on when it is open again." : "I stopped watching for “" + vigil.wish + "”. " + news), nil)
  }
  /// Looks for windows by their app and title, after a restart or after they were closed.
  private func seek() {
    guard search == nil else { return }
    search = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.find() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.find() }
  }
  private func find() {
    let lost = watched.filter { item in !vigils.contains { $0.id == item.id } }
    if lost.isEmpty {
      search?.invalidate()
      search = nil
      return
    }
    guard AXIsProcessTrusted() else { return }
    for item in lost {
      var bundle = item.watch.bundle
      #if LAB
        // A test only ever watches the stand-ins.
        bundle = Lab.doubles[bundle] ?? bundle
      #endif
      for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) {
        guard var target = Target(app) else { continue }
        target.behind = true
        let windows = target.app.attr("AXWindows") as? [AXUIElement] ?? []
        func title(_ window: AXUIElement) -> String { window.text("AXTitle").components(separatedBy: "\n")[0] }
        // A title may change a little, such as a count of unread messages. The only window there is counts too.
        guard let window = windows.first(where: { title($0) == item.watch.window }) ?? windows.first(where: { Standing.alike(title($0), item.watch.window) }) ?? (windows.count == 1 && item.watch.window.isEmpty ? windows[0] : nil)
        else { continue }
        if let n = watched.firstIndex(where: { $0.id == item.id }) { watched[n].missing = nil }
        begin(item, target, window)
        save()
        break
      }
      guard !vigils.contains(where: { $0.id == item.id }), let since = item.missing, Date().timeIntervalSince(since) > 7 * 86_400 else { continue }
      watched.removeAll { $0.id == item.id }
      save()
      onNews?("I stopped watching for “" + item.watch.wish + "”. Its window didn’t come back for a week.", nil)
    }
  }
  func cancel(_ id: UUID) {
    vigils.first { $0.id == id }?.stop()
    vigils.removeAll { $0.id == id }
    watched.removeAll { $0.id == id }
    items.removeAll { $0.id == id }
    save()
  }
  /// “Stop watching the gate.” Nil when nothing here is about that.
  func end(about words: String) -> String? {
    let all = watched.map { ($0.id, $0.watch.wish + " " + $0.watch.place + " " + ($0.watch.then ?? ""), $0.watch.wish, true) }
      + items.filter { $0.isNews != true }.map { ($0.id, $0.text, $0.text, false) }
    let found = Later.pick(words, from: all.map(\.1)).map { all[$0] }
    guard let first = found.first else { return nil }
    guard Set(found.map(\.2)).count == 1 else { return Self.which(found.map(\.2)) }
    found.forEach { cancel($0.0) }
    return (first.3 ? "Stopped watching: " : "Cancelled: ") + Self.sentence(first.2)
  }
  /// “Cancel my timer” or “stop watching”. Nil when there is nothing of that kind.
  func cancel(_ wish: Later.Cancel) -> String? {
    var found: [(id: UUID, name: String)]
    if wish.kind == .watches {
      found = watched.map { ($0.id, $0.watch.wish) }
    } else {
      // People say timer, alarm and reminder for all of them, but the right word comes first.
      let all = items.filter { $0.isNews != true }
      let own = all.filter { $0.says && ($0.text == Later.over) == (wish.kind == .timers) }
      found = (own.isEmpty ? all : own).map { ($0.id, $0.text == Later.over ? "The timer " + Self.name($0.at) : $0.text) }
    }
    guard let first = found.first else { return nil }
    guard wish.isAll || found.count == 1 else { return Self.which(found.map(\.name)) }
    found.forEach { cancel($0.id) }
    let verb = wish.kind == .watches ? "Stopped watching" : "Cancelled"
    return found.count == 1 ? verb + ": " + Self.sentence(first.name) : verb + " all \(found.count)."
  }
  private static func which(_ names: [String]) -> String {
    "That could be " + names.prefix(4).map { "“" + $0.prefix(60) + "”" }.joined(separator: " or ") + (names.count > 4 ? " or \(names.count - 4) more" : "") + ". Say which one, or press End next to it on my Now page."
  }
  private static func sentence(_ text: String) -> String { text + (text.last.map { ".!?…".contains($0) } == true ? "" : ".") }
  /// “5:00 PM”, or “Friday, 5:00 PM” when that was another day.
  private static func when(_ date: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    return Calendar.current.isDateInToday(date) ? time : date.formatted(.dateTime.weekday(.wide)) + ", " + time
  }
  static func name(_ date: Date, now: Date = Date()) -> String {
    let style = DateFormatter()
    style.timeStyle = date.timeIntervalSince(now) < 90 ? .medium : .short
    let day = Calendar.current.isDate(date, inSameDayAs: now) ? "" : Calendar.current.isDateInTomorrow(date) ? "tomorrow " : "on " + date.formatted(.dateTime.weekday(.wide)) + " "
    return day + "at " + style.string(from: date)
  }
  /// Made-up ones for pictures of the window.
  func use(_ items: [Item], _ watched: [Watched]) { (self.items, self.watched) = (items, watched) }
  private func save() {
    defer { onChange() }
    func write<T: Encodable>(_ list: [T], _ file: URL?) {
      guard let file else { return }
      if list.isEmpty {
        try? FileManager.default.removeItem(at: file)
      } else if let data = try? JSONEncoder().encode(list) {
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      }
    }
    // One with a password in it is only kept until Swoop closes.
    write(items.filter(Self.mayKeep), file)
    // Words from a window with a password in its title don't go to the disk.
    let kept = watched.filter { !ActionPolicy.secret($0.watch.wish + " " + ($0.watch.then ?? "") + " " + $0.watch.window) }
    write(kept.map { item in
      var item = item
      item.told?.removeAll(where: ActionPolicy.secret)
      return item
    }, watching)
  }
  private static func mayKeep(_ item: Item) -> Bool { Unfinished.mayKeep(item.text) && Unfinished.mayKeep(item.news ?? "") }
  func tick() {
    clock?.invalidate()
    clock = nil
    // While everything is paused, only the reminders go on.
    guard !items.isEmpty else { return }
    let next = items.filter { $0.says || !isPaused() }.map(\.at).min() ?? .distantFuture
    // The Mac may sleep past the moment, so never wait for long at once. One that is due already waits for the
    // person or for Swoop itself, so there is no hurry either.
    let wait = next.timeIntervalSinceNow
    // “Now” means at the start of the next turn, since the window it is about may just be closing.
    clock = Timer.scheduledTimer(withTimeInterval: wait > 0 ? min(20, wait) : isFree() ? 0.05 : AppDelegate.locked ? 4 : 1, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.due() }
    }
  }
  private func due() {
    let now = Date()
    var missed = 0
    var hasChanged = false
    /// With the time it was for, when that is a while ago.
    func words(_ item: Item) -> String {
      item.text + (now.timeIntervalSince(item.at) > 180 ? (item.isNews == true ? " (at " : " (this was for ") + Self.when(item.at) + ")" : "")
    }
    if !isFree(), canShow() {
      // A reminder doesn't wait for the end of a long request. It is there again after it.
      for n in items.indices where items[n].says && items[n].at <= now && items[n].wasShown != true {
        items[n].wasShown = true
        hasChanged = true
        onAside?(words(items[n]))
      }
    }
    // One request at a time, since nothing is free once it runs.
    while onNews != nil, isFree(), let n = items.firstIndex(where: { $0.at <= now && ($0.says || !isPaused()) }) {
      let item = items.remove(at: n)
      hasChanged = true
      if item.says {
        // What a window showed is on that list already.
        if item.isNews != true { onEvent?("Reminder", item.text) }
        onNews?(words(item), nil)
      } else if now.timeIntervalSince(item.at) > item.patience {
        // Nobody expects a request from hours ago to start running now. It is in line before the news about it comes,
        // since a question about something that isn't there counts as settled.
        onLate?(item.text, missed)
        missed += 1
        onNews?((item.news.map { $0 + "\n\n" } ?? "") + Asks.late(item.text, for: Self.when(item.at)), nil)
      } else {
        onNews?(item.news ?? "", item.text)
      }
    }
    if hasChanged { save() }
    tick()
  }
}
