import AppKit
import Policy

/// A request another app, such as Claude or ChatGPT, handed to Swoop.
struct Visit {
  let id = UUID()
  let name: String
  /// What the person at the Mac said themself since it began. Only this can say yes to a step.
  var words = ""
}

@MainActor
extension Session {
  /// The words that count as the person's yes. Another app's request never does.
  var ownWords: String { visit.map(\.words) ?? pursuit?.words ?? goal }

  /// Start what another app asked for. It doesn't teach Swoop anything and it can't use what the
  /// person taught it about themself. The caller made sure that Swoop is free.
  func receive(_ text: String, from name: String) -> UUID {
    // What nobody has read yet stays in view next to it.
    let unread = unread
    leave()
    let visit = Visit(name: name)
    self.visit = visit
    limit(true)
    refresh()
    records.add(.request, name + " asked: " + text, app: target?.name ?? "")
    replying = true
    dropImages()
    broughtImages = false
    reset(for: text)
    asker = name
    // A password that an earlier request was about is no reason to keep this answer back.
    (sealed, earlier, missed, offer, recentQA) = (false, nil, nil, nil, "")
    let id = begin("Working on it…")
    if !unread.isEmpty { say(aside: unread, isNews: true) }
    // From now on a plain “no” or “stop” is about this, and not about what Swoop asked before.
    questions.getCompany()
    job = Task {
      do {
        try check(id)
        let steps = try? Router.route(text)
        if let steps, Visitor.isQuick(steps) || !canThink {
          sequence = steps
        } else {
          guard canThink else { throw Problem("Nothing I can think with is available, so I can only do simple steps, such as opening an app.") }
          sequence = [.pursue(text)]
        }
        try await advance(id)
      } catch { fail(error, id) }
    }
    // Its limits must never stay behind, whatever ended the request.
    Task {
      var idle = 0
      while self.visit?.id == visit.id {
        try? await Task.sleep(for: .seconds(1))
        idle = busy || proposal != nil ? 0 : idle + 1
        if idle > 1 { leave() }
      }
    }
    return visit.id
  }
  /// Claude hears about the limits when it starts, so it starts again when they change.
  private func limit(_ on: Bool) {
    Visitor.set(on)
    guard !reach.isEmpty else { return }
    brain.cancel()
    if canThink { brain.warm() }
  }
  /// The other app's request is over, and Swoop is only the person's again.
  func leave(stopped: Bool = false, _ message: String? = nil) {
    guard let visit else { return }
    let report: Report
    if stopped {
      report = Report(.stopped, risky.map { "It was in the middle of this, so check whether it happened: " + $0 } ?? "", id: visit.id)
    } else if let message {
      report = Report(.failed, message, id: visit.id)
    } else if failed {
      report = Report(.failed, status, id: visit.id)
    } else {
      report = Report(.done, sealed ? "" : String((result.isEmpty ? completed.joined(separator: ", ") : result).prefix(8000)), id: visit.id)
    }
    self.visit = nil
    (earlier, recentQA) = (nil, "")
    limit(false)
    onLeave?(visit, report)
  }
  /// How the other app's request stands while it runs.
  var visitReport: Report? {
    guard let visit else { return nil }
    if let proposal {
      let place = [proposal.targetName, proposal.place].filter { !$0.isEmpty }.joined(separator: " · ")
      return Report(.approval, proposal.title + (place.isEmpty ? "" : " (" + place + ")"), id: visit.id)
    }
    if let question = pursuit?.question, steering.isEmpty { return Report(.asking, question, id: visit.id) }
    return Report(.working, status, id: visit.id)
  }
  /// The other app answers a question from its own request. It is marked, so it never passes for the
  /// person's words.
  func hear(_ answer: String) -> Bool {
    guard let visit, pursuit?.question != nil, steering.isEmpty else { return false }
    steering.append("(" + visit.name + " answers, not the user) " + ActionPolicy.tidy(answer, lines: true).replacingOccurrences(of: "\n", with: " "))
    return true
  }
  /// Some steps are fine when the person asked for them and wait for their yes when another app did.
  func vet(_ request: inout Proposal) {
    guard visit != nil, !Visitor.isTrusted, request.yes == nil,
      Visitor.needsYes(request.action, label: request.label, in: request.state?.target.bundle ?? "")
    else { return }
    request.yes = .act
    request.details = "Another app can’t do this one without you."
  }
}

/// Where requests from other apps come in, once the person turned that on.
@MainActor
final class Desk {
  private weak var app: AppDelegate?
  private let session: Session
  private let path: String
  private var door: Door?
  /// What came of the last requests, for an app that asks later.
  private var past = [Report]()
  private var leaving: Task<Void, Never>?
  /// When the person stopped another app's request.
  private var refused = -1000.0
  /// The other app stopped it, not the person.
  private var isEnding = false

  init(_ app: AppDelegate, folder: URL = Worker.root) {
    self.app = app
    session = app.session
    Visitor.trust(session.preferences.bool(forKey: "trustsApps"))
    path = folder.appendingPathComponent(Doorstep.name).path
    session.onLeave = { [weak self] visit, report in self?.finish(report) }
    if isOn { open() }
  }
  /// Off until the person turns it on.
  var isOn: Bool {
    get { session.preferences.bool(forKey: "letsAppsAsk") }
    set {
      session.preferences.set(newValue, forKey: "letsAppsAsk")
      if newValue { open() } else { shut() }
    }
  }
  /// Other apps get what the person allowed for themselves. Off until the person turns it on.
  var isTrusting: Bool {
    get { Visitor.isTrusted }
    set {
      session.preferences.set(newValue, forKey: "trustsApps")
      Visitor.trust(newValue)
    }
  }
  private func open() {
    guard door == nil else { return }
    door = Door(path) { [weak self] errand in self?.answer(errand) ?? Report(.refused, "Swoop is closing.") }
  }
  func shut() {
    door?.close()
    door = nil
    if session.visit != nil { session.stop("Stopped", preserveCache: true) }
  }

  private func answer(_ errand: Errand) -> Report {
    guard isOn else { return Report(.refused, "The user turned this off in Swoop’s settings.") }
    switch errand.kind {
    case .start: return start(errand)
    // Nothing happens on the screen for that, so it doesn't matter what the person is doing.
    case .find: return app.map { Report(.done, $0.inbox.report(errand.text)) } ?? Report(.refused, "Swoop is closing.")
    case .look: break
    case .answer:
      guard errand.id == session.visit?.id, session.visit != nil else { break }
      guard session.hear(String(errand.text.prefix(4000))) else { return Report(.refused, "Swoop isn’t waiting for an answer. Use swoop_check.") }
    case .stop:
      guard errand.id == session.visit?.id, session.visit != nil else { break }
      isEnding = true
      session.stop("Stopped", preserveCache: true)
      isEnding = false
    }
    if errand.id == session.visit?.id, let report = session.visitReport { return report }
    return past.first { $0.id == errand.id } ?? Report(.refused, "Swoop doesn’t know that id. It only keeps the last few.")
  }
  private func start(_ errand: Errand) -> Report {
    let text = ActionPolicy.tidy(errand.text, lines: true)
    guard !text.isEmpty, text.count <= 4000 else { return Report(.refused, "Use 1 to 4,000 characters.") }
    if let why = busy { return Report(.refused, why) }
    guard let app else { return Report(.refused, "Swoop is closing.") }
    leaving?.cancel()
    app.host()
    let id = session.receive(text, from: Visitor.name(errand.app))
    app.showHosted()
    return session.visitReport ?? past.first { $0.id == id } ?? Report(.working, session.status, id: id)
  }
  /// Why Swoop can't take a request now. The person always comes first.
  private var busy: String? {
    if ProcessInfo.processInfo.systemUptime - refused < 30 { return "The user just stopped a request in Swoop. Ask them before you try again." }
    if AppDelegate.locked { return "The Mac is locked. Ask the user to unlock it first." }
    if app?.isPaused == true { return "The user paused Swoop. Ask them to say “go on” first." }
    if session.visit != nil { return "Swoop is still working on another app’s request. It does one at a time." }
    if session.recording || session.pumping != nil || app?.phone?.calling == true || app?.phone?.card != nil {
      return "The user is talking to Swoop right now. Try again in a minute."
    }
    if session.busy || session.proposal != nil || session.typist != nil || session.speaking || session.live || session.share
      || !session.pasted.isEmpty || app?.pill.composing == true
    {
      return "The user is using Swoop right now. Try again in a minute."
    }
    // They just got an answer, or see why something didn't work, and nobody reads that fast.
    if session.asker.isEmpty, !session.shown.isEmpty, ProcessInfo.processInfo.systemUptime - session.lastDone < 8 {
      return "The user is using Swoop right now. Try again in a minute."
    }
    session.refreshPermissions()
    return session.access ? nil : "Swoop needs Accessibility access first. The user can allow it in Swoop’s settings."
  }
  private func finish(_ report: Report) {
    let report = isEnding ? Report(.done, "Stopped. What it already did stays done.", id: report.id) : report
    past = Array(([report] + past).prefix(20))
    if report.state == .stopped { refused = ProcessInfo.processInfo.systemUptime }
    leaving?.cancel()
    leaving = Task { [weak self] in
      try? await Task.sleep(for: .seconds(8))
      guard !Task.isCancelled, let self, !session.busy, session.proposal == nil, !session.recording else { return }
      app?.hideHosted()
    }
  }
}

/// Listens on the socket that only this user can open, and answers one errand for each connection.
final class Door: @unchecked Sendable {
  private let queue = DispatchQueue(label: "local.swoop.door", attributes: .concurrent)
  private let source: DispatchSourceRead
  private let path: String

  init?(_ path: String, answer: @escaping @MainActor (Errand) -> Report) {
    guard let socket = try? Doorstep.open(path) else { return nil }
    self.path = path
    let queue = queue
    source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: queue)
    source.setCancelHandler { Darwin.close(socket) }
    source.setEventHandler {
      let guest = accept(socket, nil, nil)
      guard guest >= 0 else { return }
      Doorstep.limitWait(guest, 5)
      queue.async {
        guard Doorstep.isOurs(guest), let line = Doorstep.read(guest), let errand = try? JSONDecoder().decode(Errand.self, from: line) else {
          Darwin.close(guest)
          return
        }
        Task { @MainActor in
          let report = answer(errand)
          queue.async {
            if let data = try? JSONEncoder().encode(report) { Doorstep.write(data, to: guest) }
            Darwin.close(guest)
          }
        }
      }
    }
    source.resume()
  }
  func close() {
    source.cancel()
    unlink(path)
  }
}
