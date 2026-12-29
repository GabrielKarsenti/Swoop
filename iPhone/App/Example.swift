import Foundation

/// A made-up Mac, to look around without one and for the tests in the simulator.
enum Example {
  private static func ago(_ minutes: Double) -> Date { .now.addingTimeInterval(-minutes * 60) }

  static var care: MacCare {
    var new = MacCare()
    (new.rule, new.battery, new.isCharging) = (AwakeRule(whenDone: true), 82, true)
    new.limits = [
      PlanLimit(.claude, isWeek: false, used: 38, resets: ago(-120)), PlanLimit(.claude, isWeek: true, used: 94, resets: ago(-3300)),
      PlanLimit(.codex, isWeek: true, used: 21, resets: ago(-5000)),
    ]
    var setup = NoctalSetup()
    setup.settings.presets = [1800, 3600, 7200, 14_400]
    setup.settings.darkenDisplay = true
    (setup.settings.endFloor, setup.settings.lowPowerFloor, setup.longest) = (10, 40, 604_800)
    var noctal = NoctalState()
    (noctal.isOpen, noctal.isOn, noctal.setup) = (true, true, setup)
    noctal.rule.ends = AwakeRule(whenDone: true, low: [.init(.claude, isWeek: true, left: 5)], thenSleep: true)
    noctal.lines = ["Claude and Codex are working", "Music is paused while the lid is closed"]
    noctal.throttled = ["Google Chrome"]
    new.noctal = noctal
    return new
  }
  static var usage: UsageReport {
    var new = UsageReport()
    new.windows = [
      .init(.claude, minutes: 300, used: 38, measured: ago(2), resets: ago(-120), source: "Claude Code"),
      .init(.claude, minutes: 10_080, used: 94, measured: ago(2), resets: ago(-3300), source: "Claude Code"),
      .init(.codex, minutes: 10_080, used: 21, measured: ago(47), resets: ago(-5000), source: "Codex on this Mac"),
    ]
    new.jobs = [
      .init(id: "1", plan: .claude, title: "Plan the spring garden", state: .working, updated: ago(0.5), started: ago(12), model: "claude-opus-5-6", tokens: 1_482_300),
      .init(id: "2", plan: .codex, title: "Fix the timer’s sound", state: .waiting, updated: ago(3), started: ago(41), model: "gpt-5.5-codex", tokens: 612_450),
      .init(id: "3", plan: .claude, title: "Notes for the physics review", state: .finished, updated: ago(190), started: ago(204), model: "claude-sonnet-5-6", tokens: 208_120, isPartial: true),
      .init(id: "4", plan: .codex, title: "Rename the photos from the trip", state: .stopped, updated: ago(1500), started: ago(1510), model: nil, tokens: nil),
    ]
    // Down through the week, and up again when Codex starts over.
    new.trail = (0...56).flatMap { step -> [UsageReport.Point] in
      let at = ago(Double(56 - step) * 180)
      return [
        .init(.claude, at: at, left: max(6, 100 - Double(step) * 1.7)), .init(.codex, at: at, left: step < 20 ? 64 - Double(step) * 2 : 100 - Double(step - 20) * 0.58),
      ]
    }
    return new
  }
  static var lines: [ChatLine] {
    [
      ChatLine(id: "1", plan: .claude, title: "Plan the spring garden", folder: "Garden", updated: ago(0.5), isBusy: true),
      ChatLine(id: "2", plan: .codex, title: "Fix the timer’s sound", folder: "Timer", updated: ago(3)),
      ChatLine(id: "3", plan: .claude, title: "Notes for the physics review", folder: "School", updated: ago(190)),
      ChatLine(id: "4", plan: .codex, title: "Rename the photos from the trip", folder: "Photos", updated: ago(1500)),
      ChatLine(id: "5", plan: .claude, title: "A name for the boat", folder: "Boat", updated: ago(40_000), isArchived: true),
      ChatLine(id: "6", plan: .codex, title: "What to cook for eight", folder: "", updated: ago(60_000), web: "ChatGPT"),
    ]
  }
  static func page(_ id: String, isNew: Bool = false) -> ChatPage {
    guard id == "1" else {
      return ChatPage(
        id: id,
        words: [
          .init(isMine: true, text: "What is in this chat?"),
          .init(isMine: false, text: "Nothing, it is made up. On your own Mac, the newest words of the chat are here."),
        ])
    }
    return ChatPage(
      id: id,
      words: [
        .init(isMine: true, text: "What can go in the ground before the last frost?"),
        .init(isMine: false, text: "**Peas, spinach and radishes** can. Tomatoes and basil should wait until the nights stay above 10 °C."),
        .init(isMine: true, text: "Make a plan for the two beds"),
        .init(isMine: false, text: "The left bed gets peas along the back and spinach in front. I’m working on the right one."),
      ],
      catchUp: .init(
        done: "The left bed is planned: peas at the back, spinach in front.", now: "Claude is working on the right bed.",
        next: "Say whether you want tomatoes or peppers.", written: isNew ? .now : ago(4)))
  }
}
