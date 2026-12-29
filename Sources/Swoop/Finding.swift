import AppKit
import IOKit.ps
import Policy

/// A question Swoop is looking up. It asks where the answer would be, goes there, reads the
/// page and tries a few more places before giving up.
struct Finding {
  let question: String
  var place: Places.Place
  var searched: Bool
  var tries = 0
  var steps = [String]()
  var places = [String]()
}

@MainActor
extension Session {
  /// Look things up in the browser when Swoop can't answer by itself.
  var finds: Bool {
    get { !preferences.bool(forKey: "neverFind") }
    set { preferences.set(!newValue, forKey: "neverFind") }
  }

  /// Where an answer is known to be, without asking the model.
  func known(_ question: String) -> Places.Place? {
    if let url = notebook.lessons.route(for: question) {
      return Places.Place(name: url.host ?? "that page", url: url)
    }
    return Places.find(question)
  }

  func look(for question: String, at place: Places.Place) throws -> Proposal {
    guard finds else {
      throw Problem("Turn on “Find answers online” in Controls and I’ll look that up.")
    }
    finding = Finding(
      question: question, place: place, searched: place.name == "Google", places: [place.name])
    sequence.insert(.find(question), at: 0)
    result = ""
    status = "Looking in " + place.name + "…"
    // Chrome has the user's sign-ins, so prefer it over the default browser.
    let front = target.flatMap { Sites.known.contains($0.bundle) ? $0.bundle : nil }
    return try visit(place.url, in: front ?? "com.google.Chrome")
  }

  func find(_ question: String, current: Target?, id: UUID) async throws -> Proposal? {
    guard var quest = finding, quest.question == question else {
      guard let place = known(question) ?? Places.search(question) else {
        throw Problem("I don’t know where to look for that.", gap: true)
      }
      return try look(for: question, at: place)
    }
    guard let current, Sites.known.contains(current.bundle), current.valid, access else {
      throw Problem("The browser isn’t in front anymore, so I stopped looking.")
    }
    status = "Reading " + quest.place.name + "…"
    let view = try await settled(current, id: id)
    let page = view.page
    if let page, Finding.asksToSignIn(page) {
      throw Problem("Sign in to " + quest.place.name + " in " + current.name + " once, then ask me again.")
    }
    let image = try? await contextImage(current, fresh: true, look: true)
    try check(id)
    let labels = view.entries.filter { !ActionPolicy.fields.contains($0.info.role) }
      .map(\.info.label).joined(separator: "\n")
    let reply = try await think(
      Request(
        op: "read", text: question, context: Facts.today + "\n\n" + labels.prefix(5000), ocr: image?.ocr,
        image: image?.png))
    try check(id)
    let answer = reply.text ?? ""
    if !answer.uppercased().contains("NOT HERE"), !Places.givesUp(answer) {
      answered = true
      let site = page?.host ?? quest.place.url.host ?? quest.place.name
      result = answer + "\n\nFrom " + site.replacingOccurrences(of: "www.", with: "") + "."
      if let url = Lessons.page(page ?? quest.place.url), !quest.searched || quest.tries > 0 {
        try? notebook.found(question, at: url)
      }
      finding = nil
      return nil
    }
    let text = (labels + " " + (image?.ocr ?? "")).lowercased()
    if text.contains("continue with google") || text.contains("log in to continue") {
      throw Problem("Sign in to " + quest.place.name + " in " + current.name + " once, then ask me again.")
    }
    quest.tries += 1
    finding = quest
    if quest.tries <= 4, let next = try await clue(question, in: view, image: image, id: id) {
      quest.steps.append(next.title)
      finding = quest
      sequence.insert(.find(question), at: 0)
      return next
    }
    if !quest.searched, !Places.personal(question), let place = Places.search(question) {
      quest.place = place
      quest.searched = true
      quest.tries = 2
      quest.places.append(place.name)
      finding = quest
      sequence.insert(.find(question), at: 0)
      status = "Searching…"
      return try visit(place.url, in: current.bundle)
    }
    throw Problem(
      "I looked in " + quest.places.joined(separator: " and ")
        + " and couldn’t find that. Tell me where it is and I’ll remember.", gap: true)
  }

  /// Wait until a page stops changing. The limit covers slow pages.
  private func settled(_ current: Target, id: UUID) async throws -> ViewState {
    let limit = ProcessInfo.processInfo.systemUptime + 9
    var size = -1
    var last: ViewState?
    try await Task.sleep(for: .milliseconds(400))
    while true {
      try check(id)
      expectedWindow = nil
      if let view = try? await snapshot(current, true) {
        if view.page != nil, view.entries.count > 12, abs(view.entries.count - size) <= view.entries.count / 25 { return view }
        size = view.entries.count
        last = view
      }
      if ProcessInfo.processInfo.systemUptime > limit {
        guard let last else { throw Problem("That page didn’t load. Try again.") }
        return last
      }
      try await Task.sleep(for: .milliseconds(250))
    }
  }

  /// Pick the next safe step on this page: a link, a tab or a scroll.
  private func clue(_ question: String, in view: ViewState, image: ScreenImage?, id: UUID)
    async throws -> Proposal?
  {
    var options = [Proposal]()
    let entries = view.entries.filter {
      Places.step(
        role: $0.info.role, subrole: $0.element.text("AXSubrole"), link: $0.link, from: view.page)
        && ActionPolicy.allowedPress($0.info) && $0.element.inPage
    }
    let near = entries.filter { Rules.related(question, $0.info.label) }
    let rest = entries.filter { !Rules.related(question, $0.info.label) }
    for entry in near + rest where options.count < 70 {
      if let item = try? control(entry, in: view, explicit: false), item.decision == .review {
        options.append(item)
      }
    }
    options.append(
      Proposal(action: .scroll(-1), state: view, title: "Scroll down", explicit: false))
    status = "Looking for a way there…"
    let reply = try await think(
      Request(
        op: "plan", text: "Find the page that shows this: " + question,
        controls: options.enumerated().map { Control($0.offset + 1, "step", $0.element.title) },
        ocr: image?.ocr, completed: finding?.steps ?? []))
    try check(id)
    guard let n = reply.id, n > 0, n <= options.count else { return nil }
    let choice = options[n - 1]
    // Scrolling on is how the rest of a long page is read. At its end the scroll itself says so.
    if case .scroll = choice.action { return choice }
    return finding?.steps.contains(choice.title) == true ? nil : choice
  }
}

extension AXUIElement {
  /// Part of the page, not the browser's own tabs and bars.
  fileprivate var inPage: Bool {
    var el = element("AXParent")
    for _ in 0..<60 {
      guard let now = el else { return false }
      if now.text("AXRole") == "AXWebArea" { return true }
      el = now.element("AXParent")
    }
    return false
  }
}

extension Finding {
  static func asksToSignIn(_ url: URL) -> Bool {
    let host = url.host?.lowercased() ?? ""
    let path = url.path.lowercased()
    return host.hasPrefix("accounts.") || host.hasPrefix("auth.") || host.hasPrefix("login.")
      || ["/login", "/signin", "/sign-in", "/log-in"].contains { path.hasPrefix($0) }
  }
}

/// Facts this Mac reports about itself.
enum Facts {
  /// The model has no clock, and “tomorrow” needs one.
  static var today: String {
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US")
    date.dateStyle = .full
    return "Today is " + date.string(from: Date()) + "."
  }
  static func answer(_ fact: Fact) -> String? {
    let date = DateFormatter()
    switch fact {
    case .time:
      date.timeStyle = .short
      return "It’s " + date.string(from: Date()) + "."
    case .date:
      date.dateStyle = .full
      return "It’s " + date.string(from: Date()) + "."
    case .version:
      let v = ProcessInfo.processInfo.operatingSystemVersion
      return "macOS \(v.majorVersion).\(v.minorVersion)"
        + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "") + "."
    case .storage:
      let keys: Set<URLResourceKey> = [
        .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey,
      ]
      guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
        let free = values.volumeAvailableCapacityForImportantUsage, let all = values.volumeTotalCapacity
      else { return nil }
      func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
      return size(free) + " free of " + size(Int64(all)) + "."
    case .battery:
      guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
        let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
      else { return nil }
      for source in list {
        guard
          let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
            as? [String: Any], let now = data[kIOPSCurrentCapacityKey] as? Int,
          let full = data[kIOPSMaxCapacityKey] as? Int, full > 0
        else { continue }
        let charging = data[kIOPSIsChargingKey] as? Bool == true
        let left = data[kIOPSTimeToEmptyKey] as? Int ?? -1
        return "\(now * 100 / full)%" + (charging ? ", charging" : "")
          + (!charging && left > 0 ? ", about \(left / 60) h \(left % 60) min left" : "") + "."
      }
      return nil
    }
  }
}
