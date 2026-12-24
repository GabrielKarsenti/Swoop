import AppKit
import Policy

@MainActor
extension Session {
  /// Press one button in an app that stays behind the others. The press goes straight to the
  /// button, so the pointer, the keyboard and the front window are left alone.
  func backstage(_ wish: Backstage, id: UUID) async throws -> Proposal? {
    guard access else { throw Problem("Enable Accessibility in Permissions.") }
    let found = await Task.detached { AppChoice.matching(wish.app, in: AppInventory.installed()) }.value
    try check(id)
    guard let app = found.first else { throw Problem("I don’t know an app called “" + wish.app + "”.", gap: true) }
    guard found.count == 1 else { throw Problem("Multiple matching apps. Open one manually.") }
    guard let running = AppInventory.current(app), var there = Target(running) else {
      throw Problem(app.name + " isn’t open, so there is nothing to press in the background.")
    }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == there.pid {
      sequence.insert(.press(wish.thing), at: 0)
      return nil
    }
    guard there.bundle != "com.apple.systempreferences" else {
      throw Problem("I only change System Settings with it in front.")
    }
    there.behind = true
    status = "Looking in " + app.name + "…"
    let view = try await snapshot(there, true)
    try check(id)
    guard let number = wish.pick(from: view.controls), let item = view.entries.first(where: { $0.info.id == number })
    else {
      let more = wish.thing.contains(" and ") || wish.thing.contains(" then ")
      throw Problem(
        more
          ? "In the background I press one button at a time."
          : "I don’t see exactly one button called “" + wish.thing + "” in " + app.name + ", so I left it alone.")
    }
    let step = try control(item, in: view, explicit: true)
    // The countdown shows what is about to happen. That only helps when the user can see it.
    guard Access.allows(.freely) || (step.yes == nil && [.quick, .review].contains(step.decision) && item.element.dialog == nil)
    else {
      throw Problem("“" + item.info.label + "” can be hard to take back, so I only press it with " + app.name + " in front.")
    }
    return step
  }
}

extension Desktop {
  /// Nobody is looking at an app in the background, so look for them and say what was seen.
  static func seen(_ item: Found, in state: ViewState) async -> Outcome {
    let target = state.target
    let said = "Pressed “" + item.info.label + "” in " + target.name + ", in the background. "
    for _ in 0..<8 {
      try? await Task.sleep(for: .milliseconds(100))
      let now = item.element.label
      if !now.isEmpty, now != item.info.label, ActionPolicy.clean(now), !ActionPolicy.hides(now) {
        return Outcome(said + "The button now says “" + String(now.prefix(60)) + "”.")
      }
    }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
      return Outcome("Pressed “" + item.info.label + "”, and " + target.name + " came to the front by itself.")
    }
    let after = await Task.detached { try? ViewState(target, scan: true).mark }.value
    return Outcome(
      said + (after == state.mark ? "I saw nothing change, so check it." : "Something in its window changed."))
  }
}
