import AppKit
import Policy

@MainActor
extension Session {
  enum MatchKind { case guide, focus, press }
  func guide(_ text: String, current: Target, id: UUID) async throws {
    guard let image = try await contextImage(current, fresh: true, look: true) else {
      throw Problem("No window image.")
    }
    try check(id)
    status = "Locating the control…"
    let answer = try await think(
      Request(op: "point", text: text, ocr: image.ocr, image: image.png))
    try check(id)
    try image.validate(current)
    guard let pt = answer.point, pt.count == 2, pt.allSatisfy({ (0...1000).contains($0) })
    else { throw Problem("No reliable match. Try its visible label.") }
    let rect = image.rect
    Desktop.highlight(
      CGRect(
        x: rect.minX + rect.width * CGFloat(pt[0]) / 1000 - 18,
        y: rect.minY + rect.height * CGFloat(pt[1]) / 1000 - 16, width: 36, height: 32))
    result = "Estimated location in " + current.name + "."
  }

  func match(_ text: String, current: Target, kind: MatchKind, id: UUID) async throws -> Proposal? {
    if kind != .guide, let (item, view) = remembered(text, current: current),
      ActionPolicy.fields.contains(item.info.role) || kind == .press
    {
      try check(id)
      Desktop.highlight(item.rect)
      return try control(item, in: view, explicit: named(text, item, in: current), said: text)
    }
    let view = try await snapshot(current, true)
    try check(id)
    absorb(view)
    let options = view.controls.filter { info in
      switch kind {
      case .guide: return true
      case .focus: return ActionPolicy.fields.contains(info.role)
      case .press:
        return ActionPolicy.buttons.contains(info.role) || ActionPolicy.fields.contains(info.role)
      }
    }
    guard !options.isEmpty else {
      throw Problem("No labeled targets. Try Guide with a window image.", gap: true)
    }
    var selected = Rules.exact(text, options) ?? layout(text, options, in: current)
    let exact = selected != nil
    if selected == nil {
      // A known duplicate or a manual-only target must never be reinterpreted
      // as an instruction to act on a different button.
      if options.filter({ Rules.exact(text, [$0]) != nil }).count > 1 {
        throw Problem("Several controls have that label.", gap: canThink)
      }
      // The brain sees the whole screen and the request, so it picks better.
      if canThink { throw Problem("Nothing here is called “" + text + "”.", gap: true) }
      status = "Matching visible controls…"
      var frame = try await contextImage(current)
      try check(id)
      func select() async throws -> Int? {
        let reply = try await think(
          Request(
            op: "select", text: text, controls: Array(options.prefix(120)),
            ocr: frame?.ocr, image: frame?.png))
        try check(id)
        try frame?.validate(current)
        return reply.id
      }
      selected = try await select()
      if (selected ?? 0) == 0, frame == nil,
        let image = try? await contextImage(current, fresh: true, look: true)
      {
        // Labels weren’t enough. Try once more with a picture.
        frame = image
        try check(id)
        selected = try await select()
      }
    }
    guard let item = view.entries.first(where: { $0.info.id == selected }),
      options.contains(item.info)
    else { throw Problem("No unique target. Try its exact label.", gap: true) }
    try view.validate(item)
    Desktop.highlight(item.rect)
    if kind == .guide {
      result = "Highlighted “" + item.info.label + "” in " + current.name + "."
      return nil
    }
    return try control(item, in: view, explicit: exact, said: text)
  }

  /// Find something in the front app that shares a word with the request. A page opened
  /// by an earlier step gets a few seconds to load. Returns nil when nothing matches.
  func inside(_ text: String, current: Target, id: UUID) async throws -> Proposal? {
    let limit = ProcessInfo.processInfo.systemUptime + (completed.isEmpty ? 0 : canThink ? 2 : 6)
    let start = ProcessInfo.processInfo.systemUptime
    var unread = 0.0
    status = "Looking in " + current.name + "…"
    if let (item, view) = remembered(text, current: current) {
      Desktop.highlight(item.rect)
      return try control(item, in: view, explicit: named(text, item, in: current), said: text)
    }
    while true {
      do {
        let view = try await snapshot(current, true)
        try check(id)
        // A page that was just opened may not be readable yet.
        if current.web, view.page == nil || !view.loaded { unread = start + 3 } else { unread = 0 }
        absorb(view)
        if let known = layout(text, view.controls, in: current),
          let item = view.entries.first(where: { $0.info.id == known })
        {
          Desktop.highlight(item.rect)
          return try control(item, in: view, explicit: true, said: text)
        }
        let options = view.controls.filter {
          (ActionPolicy.buttons.contains($0.role) || ActionPolicy.fields.contains($0.role))
            && Rules.related(text, $0.label)
        }
        // Without Claude, still open the one email or row that has the user's words in it.
        if !canThink, let row = Rules.row(text, in: view.controls),
          let item = view.entries.first(where: { $0.info.id == row })
        {
          Desktop.highlight(item.rect)
          return try step(on: item, in: view, said: text)
        }
        if !options.isEmpty,
          let item = try await pick(text, from: options, in: view, id: id)
        {
          return item
        } else if !options.isEmpty, !canThink {
          return nil
        }
      } catch let error as Problem where ProcessInfo.processInfo.systemUptime < limit {
        // The page or its title changed while loading. Look again until the limit.
        _ = error
      }
      guard ProcessInfo.processInfo.systemUptime < max(limit, unread) else { return nil }
      try await Task.sleep(for: .milliseconds(300))
      try check(id)
    }
  }
  /// The user's words name this control, exactly or through a known layout.
  private func named(_ text: String, _ item: Found, in current: Target) -> Bool {
    Rules.exact(text, [item.info]) != nil || Rules.normal(item.info.label) == Sites.name(text)
      || layout(text, [item.info], in: current) != nil
  }
  /// What this app calls the thing the user asked for, such as “New chat” in Claude.
  private func layout(_ text: String, _ controls: [Control], in current: Target) -> Int? {
    for label in Layouts.labels(for: text, in: current.bundle) + [Layouts.bare(text)] {
      let same = controls.filter {
        Rules.normal($0.label) == label
          && (ActionPolicy.buttons.contains($0.role) || ActionPolicy.fields.contains($0.role))
      }
      if same.count == 1 { return same[0].id }
    }
    return nil
  }
  private func pick(_ text: String, from options: [Control], in view: ViewState, id: UUID)
    async throws -> Proposal?
  {
    let wanted = Sites.name(text)
    let same = options.filter { Rules.normal($0.label) == wanted }
    guard same.count < 2 else {
      if canThink { return nil }
      throw Problem("Several controls have that label.")
    }
    var selected = same.first?.id
    if selected == nil, canThink { return nil }
    if selected == nil {
      selected = try await think(
        Request(op: "select", text: text, controls: Array(options.prefix(120)))
      ).id
      try check(id)
    }
    guard let selected, selected > 0,
      let item = view.entries.first(where: { $0.info.id == selected }), options.contains(item.info)
    else { return nil }
    try view.validate(item)
    Desktop.highlight(item.rect)
    return try control(item, in: view, explicit: !same.isEmpty, said: text)
  }

  func control(_ item: Found, in view: ViewState, explicit: Bool, said: String? = nil) throws
    -> Proposal
  {
    let info = item.info
    let focus = ActionPolicy.fields.contains(info.role)
    if focus {
      guard item.element.settable("AXFocused") else {
        throw Problem("This field can’t take focus.")
      }
    } else {
      guard ActionPolicy.care(info, in: view.target.bundle) != .never, item.link.map(ActionPolicy.follows) ?? true else {
        throw Problem("I couldn’t press “" + info.label + "” that way.", gap: true)
      }
      // Some apps give a button no press action. A click where it is does the same.
      if explicit, !item.element.pressable { return try clicking(item, in: view) }
      guard item.element.pressable else { throw Problem("“" + info.label + "” can’t be pressed.", gap: true) }
    }
    let title = (focus ? "Focus “" : "Press “") + info.label + "”"
    let details =
      info.role == "AXLink"
      ? item.link?.absoluteString ?? "The app hides this link’s destination." : info.role
    var step = Proposal(
      action: focus ? .focus(info.id) : .press(info.id), state: view,
      title: title, explicit: explicit, quick: quick, details: details, said: said)
    if step.decision == .confirm {
      step.weigh(info.label, dialog: item.element.dialog != nil)
      if step.yes == .send, let text = Desktop.pending(in: view.target)?.text, !text.isEmpty {
        step.details = text
      }
    } else if let link = item.link, ActionPolicy.downloads(link) {
      // It says “Get started” and puts an installer in Downloads.
      (step.yes, step.deed) = (.act, .install)
    }
    return step
  }

  /// A click in the middle of an item, for what has no press action of its own.
  func clicking(_ item: Found, in view: ViewState) throws -> Proposal {
    let label = item.info.label
    let point = CGPoint(x: item.rect.midX, y: item.rect.midY)
    guard view.frame.contains(point) else { throw Problem("That item is out of view. Scroll first.") }
    Desktop.highlight(item.rect)
    var step = Proposal(
      action: .click(label), state: view, title: "Click “" + label + "”", explicit: true, quick: quick,
      details: Thinking.title(item.info.role), spot: point)
    if ActionPolicy.buttons.contains(item.info.role) {
      step.weigh(label, around: item.element.dialog?.message ?? "", dialog: item.element.dialog != nil)
      if step.yes == .send { step.details = Desktop.pending(in: view.target)?.text ?? label }
    }
    return step
  }

  /// A planner may select one numbered capability at a time. It has no channel
  /// for returning script, typed text, URLs, screen coordinates or keystrokes.
  func planned(_ text: String, current: Target?, id: UUID) async throws -> Proposal? {
    var view: ViewState?
    if let current, access, current.eligible {
      view = try await snapshot(current, true)
    }
    let installed = await Task.detached { AppInventory.installed() }.value
    try check(id)
    var options = [Proposal]()
    let normalized = " " + Rules.normal(text) + " "
    let choices = installed.filter {
      $0.bundle != current?.bundle
        && (Rules.apps[$0.bundle] != nil || normalized.contains(" " + Rules.normal($0.name) + " "))
    }
    for app in choices.prefix(30) where choices.filter({ $0.name == app.name }).count == 1 {
      options.append(launch(app, explicit: false))
    }
    if let view {
      for action in Rules.simpleActions {
        options.append(
          Proposal(action: action, state: view, title: action.summary, explicit: false))
      }
      for entry in view.entries where options.count < 110 {
        guard
          ActionPolicy.buttons.contains(entry.info.role)
            || ActionPolicy.fields.contains(entry.info.role)
        else { continue }
        if let item = try? control(entry, in: view, explicit: false), item.decision == .review {
          options.append(item)
        }
      }
    }
    guard !options.isEmpty else { throw Problem("There are no available actions.") }
    let frame = try await contextImage(
      current, fresh: !completed.isEmpty, look: current?.eligible == true)
    try check(id)
    let menu = options.enumerated().map { Control($0.offset + 1, "step", $0.element.title) }
    status = "Planning step \(completed.count + 1) of \(Router.limit)…"
    let reply = try await think(
      Request(
        op: "plan", text: text, controls: menu,
        context: "Current app: " + (current?.name ?? "none"), ocr: frame?.ocr, completed: completed,
        image: frame?.png))
    try check(id)
    try view?.validate()
    if let current { try frame?.validate(current) }
    guard let n = reply.id, n > 0, n <= options.count else {
      result = completed.isEmpty ? "No supported step found." : completed.joined(separator: " · ")
      return nil
    }
    let suggestion = options[n - 1]
    guard !completed.contains(suggestion.title) else {
      throw Problem("Stopped at a repeated step.")
    }
    return suggestion
  }
}
