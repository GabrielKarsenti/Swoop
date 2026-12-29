import ActivityKit
import BackgroundTasks
import Foundation

/// Swoop's Live Activities: one for a request that goes on after they left the app, and one while Noctal
/// keeps the Mac awake for a limited time. iOS lets an app start one only while it is on screen.
@MainActor
final class Activities {
  static let shared = Activities()
  enum Kind: String { case requests, awake, details, connection }
  /// All are on until the person says otherwise, but for words on the Lock Screen.
  nonisolated static func isOn(_ kind: Kind) -> Bool { Shelf.defaults.object(forKey: "live " + kind.rawValue) as? Bool ?? (kind != .details) }
  static func set(_ kind: Kind, _ on: Bool) {
    Shelf.defaults.set(on, forKey: "live " + kind.rawValue)
    if on { return }
    if kind == .requests { shared.endRequest(nil) }
    if kind == .awake { shared.endAwake() }
  }
  static var areAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

  private var request: Activity<RequestActivity>? { Activity<RequestActivity>.activities.first { $0.activityState == .active || $0.activityState == .stale } }
  private var awake: Activity<AwakeActivity>? { Activity<AwakeActivity>.activities.first { $0.activityState == .active || $0.activityState == .stale } }

  /// Brings both up to date. `isLive` while the app hears from the Mac, so it will know when something changes.
  func take(_ new: Glance, isLive: Bool = false) {
    if let request {
      let state = Self.state(new)
      if state.isOver { endRequest(state) } else if request.content.state != state || request.activityState == .stale || !isLive { update(request, state, stale: isLive ? 600 : 60) }
    }
    keepAwake(new)
  }
  /// They leave the app while Swoop works.
  func leave(_ glance: Glance, since start: Date) {
    guard Self.isOn(.requests), Self.areAllowed, glance.works, request == nil else { return }
    let content = ActivityContent(state: Self.state(glance), staleDate: .now + 600, relevanceScore: 100)
    _ = try? Activity.request(attributes: RequestActivity(mac: glance.mac, started: start), content: content)
  }
  /// They see it in the app now.
  func comeBack() { endRequest(nil) }
  /// Nothing more is heard from the Mac, so it can't say how far it is.
  func lose() {
    guard let request else { return }
    update(request, request.content.state, stale: 0)
  }
  func endAll() {
    endRequest(nil)
    endAwake()
  }

  private static func state(_ new: Glance) -> RequestActivity.ContentState {
    var state = RequestActivity.ContentState()
    (state.doing, state.line) = (new.state.doing.flatMap(Doing.init) ?? .working, new.state.line ?? "")
    if let question = new.state.question { (state.question, state.asks, state.isYesNo, state.doing) = (question.id, question.title, !question.yes.isEmpty, .asking) }
    (state.isOver, state.hasFailed, state.isOpen) = (!new.works, new.state.failed, isOn(.details))
    return state
  }
  private func update(_ activity: Activity<RequestActivity>, _ state: RequestActivity.ContentState, stale: TimeInterval) {
    let content = ActivityContent(state: state, staleDate: .now + stale, relevanceScore: 100)
    let id = activity.id
    inLine { await Self.update(RequestActivity.self, id, content) }
  }
  /// With how it went, it stays for a few minutes.
  private func endRequest(_ state: RequestActivity.ContentState?) {
    let content = state.map { ActivityContent(state: $0, staleDate: nil) }
    inLine { await Self.end(RequestActivity.self, content) }
  }
  /// One after the other, so an older one never comes last.
  private var line: Task<Void, Never>?
  private func inLine(_ work: @escaping @Sendable () async -> Void) {
    line = Task { [line] in
      await line?.value
      await work()
    }
  }
  private nonisolated static func update<A: ActivityAttributes>(_: A.Type, _ id: String, _ content: ActivityContent<A.ContentState>) async {
    for activity in Activity<A>.activities where activity.id == id { await activity.update(content) }
  }
  private nonisolated static func end<A: ActivityAttributes>(_: A.Type, _ content: ActivityContent<A.ContentState>?) async {
    for activity in Activity<A>.activities { await activity.end(content, dismissalPolicy: content == nil ? .immediate : .after(.now + 240)) }
  }
  /// For whoever lets iOS stop the app again after it.
  func settle() async { await line?.value }

  private func keepAwake(_ new: Glance) {
    guard let rule = new.rule, rule.hasEnd, rule.until.map({ $0 > .now }) ?? true else {
      if new.rule == nil { Shelf.defaults.removeObject(forKey: "shown") }
      return endAwake()
    }
    guard Self.isOn(.awake), Self.areAllowed else { return }
    let key = "\(Int(rule.until?.timeIntervalSince1970 ?? 0)) \(rule.whenDone) \(rule.low.count)"
    let story = rule.story()
    let state = AwakeActivity.ContentState(since: awake?.content.state.since ?? .now, until: rule.until, story: story.prefix(1).uppercased() + story.dropFirst())
    let content = ActivityContent(state: state, staleDate: rule.until, relevanceScore: 50)
    if let awake {
      if awake.content.state != state {
        let id = awake.id
        inLine { await Self.update(AwakeActivity.self, id, content) }
      }
      Shelf.defaults.set(key, forKey: "shown")
    } else if Shelf.defaults.string(forKey: "shown") != key, (try? Activity.request(attributes: AwakeActivity(mac: new.mac), content: content)) != nil {
      // Swiped away, it doesn't come back for the same time.
      Shelf.defaults.set(key, forKey: "shown")
    }
  }
  private func endAwake() {
    guard !Activity<AwakeActivity>.activities.isEmpty else { return }
    inLine { await Self.end(AwakeActivity.self, nil) }
  }
}

/// Keeps the connection while Swoop works on something and the app isn't open. iOS shows that with a card of its own,
/// where the person can end it. Without this the app hears nothing after about half a minute.
@MainActor
final class Keeper {
  private var task: BGContinuedProcessingTask?
  private var id: String?
  private var pace: Task<Void, Never>?
  /// It is over before the request is.
  var onEnd: () -> Void = {}
  var isRunning: Bool { task != nil }

  func start(_ mac: String) {
    guard id == nil, Activities.isOn(.connection), let bundle = Bundle.main.bundleIdentifier else { return }
    let id = bundle + ".request." + UUID().uuidString
    let isKnown = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] task in
      MainActor.assumeIsolated { self?.run(task) }
    }
    guard isKnown else { return }
    let ask = BGContinuedProcessingTaskRequest(identifier: id, title: String(localized: "Connected to \(mac)"), subtitle: String(localized: "Until Swoop is done"))
    // Later is no use.
    ask.strategy = .fail
    if (try? BGTaskScheduler.shared.submit(ask)) != nil { self.id = id }
  }
  private func run(_ new: BGTask) {
    guard let new = new as? BGContinuedProcessingTask, new.identifier == id else { return new.setTaskCompleted(success: true) }
    task = new
    new.expirationHandler = { [weak self] in
      Task { @MainActor in
        guard let self, self.isRunning else { return }
        self.finish(false)
        self.onEnd()
      }
    }
    new.progress.totalUnitCount = 1000
    // Nobody knows how long it takes, and iOS ends what doesn't move. It slows down and never gets to the end by itself.
    pace = Task { [weak new] in
      let start = Date.now
      while !Task.isCancelled, let new {
        new.progress.completedUnitCount = Int64(950 * (1 - exp(-Date.now.timeIntervalSince(start) / 240)))
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }
  func finish(_ isDone: Bool = true) {
    pace?.cancel()
    pace = nil
    if let id, task == nil { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
    if isDone { task?.progress.completedUnitCount = 1000 }
    task?.setTaskCompleted(success: isDone)
    (task, id) = (nil, nil)
  }
}
