import AppKit
import Combine
import Policy

/// Short looks at the Mac, for the widgets, the Live Activities and the notifications of the iPhone and iPad.
extension PhoneLink {
  /// This many at once. A device tries every way here, and each of them is a connection.
  private static let most = 9

  /// A widget or a notification came in. It says one thing and leaves, and nothing changes because of it:
  /// not who is connected, and not whether the Mac is awake.
  func takesGlance(_ guest: Guest) -> Bool {
    guard guests.values.count(where: { $0.channel == .glance }) <= Self.most else { return false }
    Task { [weak self, weak guest] in
      try? await Task.sleep(for: .seconds(25))
      if let guest { self?.leave(guest) }
    }
    return true
  }
  /// What may be asked for on a connection like that.
  func glanced(_ message: PhoneMessage, _ guest: Guest) {
    switch message {
    case .glance: tell(guest)
    case .noctal(.on), .noctal(.off), .awake, .longer, .say, .answer, .stop:
      Task {
        if Machine.root.isHalfAwake {
          // Somebody wants something from it now, so this is no time to go back to sleep.
          app?.noctal.hold(true)
          wake()
          holdAwake()
        }
        do {
          switch message {
          case .noctal(let wish): try await app?.noctal.done(wish)
          case .awake(.some(let rule)): try await app?.noctal.keep(rule)
          case .awake(nil): try await app?.noctal.allow()
          case .longer: try await app?.noctal.keep(.longer(app?.noctal.rule))
          case .say(let text): say(text, guest)
          case .answer(let id, let yes): answer(id, yes, guest)
          default: stop()
          }
        } catch { return guest.send(.trouble(error.localizedDescription)) }
        // Whoever pressed a button sees at once what came of it.
        tell(guest, asksForLimits: false)
      }
    default: break
    }
  }
  /// Once, with limits that are not too old. Claude and Codex get a moment to say theirs.
  private func tell(_ guest: Guest, asksForLimits: Bool = true) {
    let host = asksForLimits ? app?.noctal.host : nil
    Task { [weak self, weak guest] in
      if let host {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
          var isOver = false
          let end = { @MainActor in
            guard !isOver else { return }
            isOver = true
            done.resume()
          }
          host.askAboutUsage(after: 900) { end() }
          Task {
            try? await Task.sleep(for: .seconds(4))
            end()
          }
        }
      }
      guard let self, let guest else { return }
      let new = await self.glance(withState: true, within: asksForLimits ? 8 : 2)
      guest.send(.glance(new))
    }
  }
  /// The same to a device that is connected anyway, and again when it changes. What Swoop itself does goes there as `state`.
  func followGlance(_ guest: Guest, _ on: Bool) {
    guard on, let noctal = app?.noctal, let plans = app?.plans else { return guest.glancing = nil }
    let (looks, look) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    let tell = Task { [weak self, weak guest] in
      var last: Glance?
      for await _ in looks {
        guard let new = await self?.glance(withState: false), let guest, !Task.isCancelled else { return }
        guard !new.isSame(as: last) else { continue }
        last = new
        guest.send(.glance(new))
      }
    }
    let changes = noctal.objectWillChange.merge(with: plans.objectWillChange).receive(on: RunLoop.main)
      .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true).sink { _ in look.yield() }
    let pace = Task {
      while !Task.isCancelled {
        look.yield()
        try? await Task.sleep(for: .seconds(20))
      }
    }
    guest.glancing = AnyCancellable {
      changes.cancel()
      pace.cancel()
      tell.cancel()
      look.finish()
    }
    noctal.host?.askAboutUsage(after: 900) { look.yield() }
  }
  /// How much is used, or what it was before if reading that takes longer than this. A busy Mac can need a while for it,
  /// and iOS gives a widget and a button only a few seconds.
  private func used(within limit: TimeInterval) async -> UsageReport? {
    guard let host = app?.noctal.host else { return nil }
    if reading == nil {
      reading = Task { [weak self] in
        let new = await host.usage()
        guard let self else { return }
        (lastUsed, reading) = (new, nil)
      }
    }
    let end = Date.now + limit
    while reading != nil, Date.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    return lastUsed
  }
  private func glance(withState: Bool, within limit: TimeInterval = 60) async -> Glance {
    let usage = await used(within: limit)
    // After the wait, so it is how things are now.
    var new = Glance()
    let power = Machine.power
    new.mac = Self.name
    new.isAsleep = Machine.root.isHalfAwake
    (new.rule, new.battery, new.isCharging) = (app?.noctal.rule, power.battery, power.isCharging)
    if let usage {
      new.windows = usage.windows
      // Finished ones stay for a while, so a phone that looks now and then hears about them.
      new.jobs = Array(usage.jobs.filter { $0.state == .working || $0.state == .waiting || usage.at.timeIntervalSince($0.updated) < 6 * 3600 }.prefix(24))
      for n in new.jobs.indices { (new.jobs[n].tokens, new.jobs[n].isPartial) = (nil, false) }
    }
    if withState {
      new.state = shownState
      new.state.ideas = nil
      new.state.heard = ""
    }
    return new
  }
}
