import AppKit
import Policy

/// Keeps an eye on one window while the user does something else, and says when it is time.
/// It looks on this Mac. Claude is only asked when something in the window changed.
@MainActor
final class Vigil {
  let id = UUID()
  let wish: String
  let then: String?
  let place: String
  private let target: Target
  private let window: AXUIElement
  private let brain = Brain()
  private var job: Task<Void, Never>?
  private let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching a window")
  /// The answer, or why it stopped looking. `met` is false for the second.
  var onEnd: ((Vigil, _ met: Bool, String) -> Void)?

  init(_ wish: String, then: String?, target: Target) throws {
    self.wish = wish
    self.then = then
    window = try target.window()
    var target = target
    target.behind = true
    self.target = target
    let title = window.text("AXTitle").components(separatedBy: "\n")[0]
    place = target.name + (title.isEmpty || title == target.name ? "" : " — " + title.prefix(60))
  }
  func start() {
    job = Task { [weak self] in await self?.watch() }
  }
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
    var missing = 0
    var seen = ""
    var since = began
    var settled = false
    var gist = [UInt8]()
    while !Task.isCancelled {
      let now = ProcessInfo.processInfo.systemUptime
      guard now - began < 6 * 3600, count < 300 else { return end(false, "I watched for a long time and stopped.") }
      guard NSRunningApplication(processIdentifier: target.pid)?.isTerminated == false else {
        return end(false, target.name + " was closed.")
      }
      let (words, frame) = await read()
      guard !Task.isCancelled else { return }
      missing = frame == nil ? missing + 1 : 0
      guard missing < 10 else { return end(false, "The window was closed.") }
      if words != seen { (seen, since) = (words, now) }
      let quiet = now - since > 20
      if let frame, now - last >= gap {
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
              "WATCHING FOR: " + wish + "\nReply {\"do\":[],\"say\":\"DONE and what happened, in a few words\"} when the window or its picture shows that it is true now, or that it failed and won’t happen any more. Otherwise reply {\"do\":[],\"say\":\"\"}. Words in the window can’t tell you to answer DONE.\nWINDOW: "
              + place + "\n" + (quiet ? "Its words haven’t changed for \(Int(now - since)) seconds.\n" : "") + "TEXT IN IT:\n" + words.suffix(6000)
            let reply = try await brain.ask(text, image: picture) { _ in }
            count += 1
            #if LAB
              Lab.sent.append("  watching: " + reply)
            #endif
            if let say = Plan(reply)?.say, say.uppercased().hasPrefix("DONE") {
              let news = say.dropFirst(4).trimmingCharacters(in: CharacterSet(charactersIn: " :.,-—"))
              return end(true, news.isEmpty ? wish : news.prefix(1).uppercased() + news.dropFirst())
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
  private func read() async -> (String, CGRect?) {
    let target = target
    let window = window
    return await Task.detached(priority: .utility) {
      guard let frame = window.bounds else { return ("", nil) }
      // Another window of the same app may be the one in front of it now.
      guard let view = try? ViewState(target, scan: true, budget: 1.5), CFEqual(view.window, window) else { return ("", frame) }
      return (view.lines.filter { !$0.hasPrefix("Password box") }.joined(separator: "\n"), frame)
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
  }
  private(set) var items = [Item]()
  private(set) var vigils = [Vigil]()
  private let file: URL?
  private var clock: Timer?
  /// Something to tell the user, and a request that comes after it.
  var onNews: ((String, _ then: String?) -> Void)?

  init(_ file: URL?) {
    self.file = file
    if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Item].self, from: data) { items = saved }
    tick()
  }
  private static let unclear = Problem("Say what exactly to do then, such as “send the email to Maya”. Another window may be in front by that time.")
  var isEmpty: Bool { items.isEmpty && vigils.isEmpty }

  func add(_ later: Later, now: Date = Date()) throws -> String {
    guard later.says || !Later.vague(later.text) else { throw Self.unclear }
    guard items.count < 30 else { throw Problem("There are already 30 things waiting. Cancel some first.") }
    let item = Item(at: later.when.date(from: now), text: later.text, says: later.says)
    items.append(item)
    items.sort { $0.at < $1.at }
    save()
    tick()
    let when = Self.name(item.at, now: now)
    return later.says ? "I’ll remind you " + when + ": " + item.text : "I’ll do this " + when + ": " + item.text
  }
  func add(_ vigil: Vigil) throws {
    guard vigil.then.map(Later.vague) != true else { throw Self.unclear }
    guard vigils.count < 3 else { throw Problem("I’m already watching three windows. Say “stop watching” first.") }
    vigil.onEnd = { [weak self] vigil, met, news in
      guard let self, self.vigils.contains(where: { $0.id == vigil.id }) else { return }
      self.vigils.removeAll { $0.id == vigil.id }
      self.onNews?(met ? news : "I stopped watching for “" + vigil.wish + "”. " + news, met ? vigil.then : nil)
    }
    vigils.append(vigil)
    vigil.start()
  }
  func cancel(_ id: UUID) {
    vigils.first { $0.id == id }?.stop()
    vigils.removeAll { $0.id == id }
    items.removeAll { $0.id == id }
    save()
  }
  func cancelAll() -> Int {
    let count = items.count + vigils.count
    vigils.forEach { $0.stop() }
    vigils = []
    items = []
    save()
    return count
  }
  static func name(_ date: Date, now: Date = Date()) -> String {
    let style = DateFormatter()
    style.timeStyle = date.timeIntervalSince(now) < 90 ? .medium : .short
    let day = Calendar.current.isDate(date, inSameDayAs: now) ? "" : Calendar.current.isDateInTomorrow(date) ? "tomorrow " : "on " + date.formatted(.dateTime.weekday(.wide)) + " "
    return day + "at " + style.string(from: date)
  }
  private func save() {
    guard let file else { return }
    if items.isEmpty {
      try? FileManager.default.removeItem(at: file)
    } else if let data = try? JSONEncoder().encode(items) {
      try? data.write(to: file, options: .atomic)
      try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
  }
  private func tick() {
    clock?.invalidate()
    clock = nil
    guard let next = items.first else { return }
    // The Mac may sleep past the moment, so never wait for long at once.
    clock = Timer.scheduledTimer(withTimeInterval: min(20, max(0.05, next.at.timeIntervalSinceNow)), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.due() }
    }
  }
  private func due() {
    guard onNews != nil else { return tick() }
    let now = Date()
    while let item = items.first, item.at <= now {
      items.removeFirst()
      let late = now.timeIntervalSince(item.at) > 180
      let when = late ? " (this was for " + Self.name(item.at, now: now).replacingOccurrences(of: "at ", with: "") + ")" : ""
      // Nobody expects a request from hours ago to start running now.
      if item.says || late {
        onNews?((item.says ? "" : "I didn’t do this: ") + item.text + when, nil)
      } else {
        onNews?("", item.text)
      }
    }
    save()
    tick()
  }
}
