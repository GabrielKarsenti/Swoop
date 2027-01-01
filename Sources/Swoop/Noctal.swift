import Combine
import Foundation
import NoctalKit
import Policy

/// Noctal, which is part of Swoop and keeps the Mac awake, also with the lid closed. The window, the menu, the voice
/// and the phone all change it here, one after the other. The engine and the moon in the menu bar are in `NoctalKit`.
@MainActor
final class Noctal: ObservableObject {
  @Published private(set) var state = NoctalState()
  /// What ends it, with a clock time. Nil while the Mac may sleep.
  @Published private(set) var rule: AwakeRule?
  /// Something the person should hear about.
  var onNews: (String) -> Void = { _ in }
  /// One of its windows is about to show.
  var onWindow: () -> Void = {}
  /// A phone may show how much was used while nobody looked.
  var isFollowed: () -> Bool = { false }
  /// Nil for pictures and checks, which leave the Mac alone.
  private(set) var host: NoctalHost?
  private let plans: Plans
  private var line: Task<Void, Never>?
  /// Until this is through, it refuses whatever it is asked.
  private(set) var opening: Task<Void, Never>?
  private var pending = 0
  private var trouble = ""

  init(_ plans: Plans) { self.plans = plans }

  /// Goes on with what it did when Swoop quit.
  func start(_ preferences: UserDefaults) {
    guard host == nil, !AppDelegate.isTrial else { return }
    var hooks = NoctalHost.Hooks()
    hooks.say = { [weak self] in self?.onNews($0) }
    hooks.opens = { [weak self] in self?.onWindow() }
    hooks.isFollowed = { [weak self] in self?.isFollowed() == true }
    hooks.limits = { [plans] pause in
      await plans.refresh(after: pause)
      return plans.told
    }
    #if LAB
      let host = NoctalHost.pretend(in: Lab.folder, preferences, hooks: hooks) { Lab.note($0) }
    #else
      let host = NoctalHost(preferences, hooks: hooks)
    #endif
    self.host = host
    host.onChange = { [weak self] in self?.take() }
    opening = Task {
      await host.start()
      // Once, so the first one who asks has all the settings to look at.
      await host.look()
      take()
      // Until 4.4 Swoop kept the Mac awake by itself and wrote it down here.
      let old = preferences.data(forKey: "awakeRule").flatMap { try? JSONDecoder().decode(AwakeRule.self, from: $0) }
      ["awakeRule", "awakeOwed", "awakeOptions"].forEach(preferences.removeObject)
      if let old, rule == nil, old.until ?? .distantFuture > Date() { try? await keep(old) }
    }
  }
  /// Swoop quits, or another one takes over in a moment. False while the Mac can't sleep normally again, so Swoop stays to go on trying.
  func leave(handsOver: Bool) async -> Bool {
    guard let host else { return true }
    guard handsOver else { return await host.quit() }
    await host.handOver()
    return true
  }

  // MARK: Looking

  /// Keeps `state` current until the task that called it is cancelled.
  func watch() async {
    while !Task.isCancelled {
      await host?.look()
      try? await Task.sleep(for: .seconds(4))
    }
  }
  private func take() {
    guard let host, pending == 0 else { return }
    var new = host.state
    (new.problem, new.changes) = (state.problem, state.changes)
    if new != state { state = new }
    if host.rule != rule { rule = host.rule }
  }
  /// For pictures of the window.
  func use(_ sample: NoctalState) { (state, rule) = (sample, sample.isOn ? sample.rule.ends : nil) }

  // MARK: Changing

  /// Does it after what was asked before. What goes wrong is in `state`.
  func tell(_ wish: NoctalWish) { Task { try? await done(wish) } }
  /// The same for somebody who waits for it.
  func done(_ wish: NoctalWish) async throws {
    guard host != nil else { return pretend(wish) }
    try await inLine { await $0.done(wish) }
  }
  /// Keeps the Mac awake by this rule from now on. The one that the moon starts with stays as it is.
  func keep(_ rule: AwakeRule) async throws {
    guard host != nil else { return self.rule = rule }
    try await inLine { await $0.keep(rule) }
  }
  func allow() async throws {
    guard host != nil else { return rule = nil }
    try await inLine { await $0.allow() }
  }
  /// At once, whatever the rule says.
  func sleepNow() async throws {
    try await inLine { await $0.release() }
    guard !Machine.root.neverSleeps else { throw Problem("Something else keeps your Mac awake, so it can’t sleep now.") }
    guard await Machine.sleep() else { throw Problem("macOS didn’t put your Mac to sleep.") }
  }
  /// While a phone uses a Mac that it woke up.
  func hold(_ on: Bool) { Task { await host?.hold(on) } }

  private func inLine(_ work: @escaping @MainActor (NoctalHost) async -> String?) async throws {
    guard let host else { return }
    let before = line
    var problem: String?
    pending += 1
    let mine = Task {
      await before?.value
      problem = await work(host)
      if let problem { trouble = problem }
      pending -= 1
      // After several at once, it says how things are only when the last is through.
      guard pending == 0 else { return }
      take()
      state.problem = trouble
      state.changes += 1
      trouble = ""
    }
    line = mine
    await mine.value
    if let problem { throw Problem(problem) }
  }
  /// Pictures and checks have no engine, so a change only shows.
  private func pretend(_ wish: NoctalWish) {
    var new = state
    switch wish {
    case .on: new.isOn = true
    case .off: new.isOn = false
    case .rule(_, let rule): new.rule = rule
    case .options(_, let options): new.setup?.settings = options
    case .logo(let percent): new.logo = new.logo.map { NoctalLogo(percent: percent ?? $0.percent, follows: percent == nil) }
    default: break
    }
    new.changes += 1
    use(new)
  }
}
