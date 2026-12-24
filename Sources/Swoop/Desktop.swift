import AppKit
import Policy

struct Proposal {
  let action: SwoopAction
  let state: ViewState?
  var title: String
  var app: AppChoice? = nil
  var selection: TextSelection? = nil
  var menuItem: AXUIElement? = nil
  var explicit = true
  var quick = false
  var details = ""
  /// Found by looking at the picture. Always reviewed.
  var guess = false
  /// The text box to type in, and the words when they are already known.
  var box: Found? = nil
  var words = ""
  /// The words take the place of everything in the box.
  var replaces = false
  /// What the user called this control, so its place can be remembered.
  var said: String? = nil
  /// Where to click, for something found by looking.
  var spot: CGPoint? = nil
  /// What Claude called a button that the app itself doesn't name.
  var named: String? = nil
  /// Needs the user's yes, in the request or when asked, even with auto-approve on.
  var yes: Assent? = nil
  /// What it does that is hard to take back.
  var deed: Deed? = nil
  /// It answers a dialog, such as “Delete this note?”.
  var dialog = false
  /// What that dialog says.
  var message = ""
  /// What a purchase comes to, read from the screen.
  var price: String? = nil
  /// A message in a live chat the user asked Swoop to hold, so it goes out without “send it”.
  var agreed = false
  /// What sends the text when the app has no Send button.
  var key: Key? = nil
  var amount = 1
  let created = ProcessInfo.processInfo.systemUptime
  let id = UUID()
  var age: TimeInterval { ProcessInfo.processInfo.systemUptime - created }
  var expired: Bool { age >= 45 }
  var decision: ActionPolicy.Decision {
    ActionPolicy.decide(
      action, bundle: state?.target.bundle ?? "", controls: state?.controls ?? [],
      app: app, explicit: explicit, quick: quick)
  }
  /// Where on the screen it happens.
  var spotlight: CGRect? {
    if let spot { return CGRect(x: spot.x - 16, y: spot.y - 16, width: 32, height: 32) }
    switch action {
    case .press(let n), .focus(let n): return state?.entries.first { $0.info.id == n }?.rect
    default: return box?.rect
    }
  }
  /// The button, menu item or link this presses.
  var label: String? {
    switch action {
    case .press(let n): return state?.entries.first { $0.info.id == n }?.info.label
    case .click(let name): return name
    case .pick(let path): return path.last
    default: return nil
    }
  }
  /// What the countdown calls it.
  var doing: String {
    switch yes {
    case .send: return "Sending"
    case .delete: return "Deleting"
    case .pay: return "Paying" + (price.map { " " + $0 } ?? "")
    default:
      for (now, then) in [("Press ", "Pressing "), ("Click ", "Clicking "), ("Choose ", "Choosing "), ("Run ", "Running "), ("Open ", "Opening ")]
      where title.hasPrefix(now) {
        return then + title.dropFirst(now.count)
      }
      return title
    }
  }
  /// Mark a step that is hard to take back. `around` is what the dialog above the button says,
  /// since “OK” alone says nothing.
  mutating func weigh(_ label: String, around: String = "", dialog: Bool = false) {
    self.dialog = dialog
    message = dialog ? around : ""
    deed = Deed.of(label) ?? (dialog && Deed.generic(label) ? Deed.of(around) : nil)
    guard let deed else { return }
    yes = deed.assent
    if deed == .pay || deed == .book { price = Deed.total(label, on: state?.lines ?? []) }
    if let price { details = "“" + label + "” · " + price }
  }
  /// The open conversation or page, when the window's title says it.
  var place: String {
    guard let state else { return "" }
    let title = state.window.text("AXTitle").components(separatedBy: "\n")[0].trimmingCharacters(in: .whitespaces)
    return title.isEmpty || Rules.normal(title) == Rules.normal(state.target.name) ? "" : String(title.prefix(60))
  }
  var targetName: String { state?.target.name ?? app?.name ?? "Swoop" }
}

struct Outcome {
  let message: String
  let nextPID: pid_t?
  init(_ message: String, pid: pid_t? = nil) {
    self.message = message
    self.nextPID = pid
  }
}

@MainActor
enum Desktop {
  static func flip(_ r: CGRect) -> CGRect {
    CGRect(
      x: r.minX, y: (NSScreen.screens.first?.frame.height ?? 0) - r.maxY, width: r.width,
      height: r.height)
  }
  static var outline: NSPanel?
  /// False when the last step was refused before it touched the app, so it didn't use up a yes.
  static var acted = true
  static func clear() {
    outline?.orderOut(nil)
    outline = nil
    Sketch.clear()
  }
  static func highlight(_ rect: CGRect) {
    clear()
    let panel = NSPanel(
      contentRect: flip(rect.insetBy(dx: -5, dy: -5)),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.level = .popUpMenu
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView?.wantsLayer = true
    panel.contentView?.layer?.borderWidth = 3
    panel.contentView?.layer?.cornerRadius = 8
    panel.contentView?.layer?.borderColor = NSColor.systemBlue.cgColor
    panel.contentView?.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.13).cgColor
    outline = panel
    panel.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if outline === panel { panel.orderOut(nil); outline = nil } }
  }

  static var previous: (pid: pid_t, window: AXUIElement, before: CGRect, after: CGRect)?
  static func execute(_ request: Proposal, approved: Bool) async throws -> Outcome {
    guard request.decision.authorized(approved: approved, age: request.age)
    else { throw Problem("Action blocked or approval expired.") }
    try Task.checkCancellation()
    let action = request.action
    if case .open(let id) = action {
      guard let app = request.app, app.bundle == id else { throw Problem("Unknown application.") }
      try AppInventory.validate(app)
      if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == id,
        Target(front)?.windowless != true
      {
        return Outcome(app.name + " is open.", pid: front.processIdentifier)
      }
      // An app that is already open comes forward at once. Spotlight finds the others.
      let isOpen = AppInventory.current(app) != nil && !UserDefaults.standard.bool(forKey: "alwaysSpotlight")
      if !isOpen, !UserDefaults.standard.bool(forKey: "neverSpotlight"),
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier != id,
        let running = await Spotlight.open(app)
      {
        if Target(running)?.windowless == true { try await reopen(app.url) }
        return Outcome("Opened " + app.name + " with Spotlight.", pid: running.processIdentifier)
      }
      try Task.checkCancellation()
      let config = NSWorkspace.OpenConfiguration()
      config.activates = true
      config.promptsUserIfNeeded = false
      let running = try await NSWorkspace.shared.openApplication(at: app.url, configuration: config)
      guard running.bundleIdentifier == id, !running.isTerminated,
        running.bundleURL?.resolvingSymlinksInPath().path == app.url.path
      else {
        throw Problem("Launch wasn’t verified.")
      }
      return Outcome("Opened " + app.name + ".", pid: running.processIdentifier)
    }
    if case .browse(let url) = action {
      guard approved, let app = request.app,
        try AppInventory.browser(for: url, preferring: app.bundle) == app
      else {
        throw Problem("Default browser changed. Ask again.")
      }
      let config = NSWorkspace.OpenConfiguration()
      config.promptsUserIfNeeded = false
      let running = try await NSWorkspace.shared.open(
        [url], withApplicationAt: app.url, configuration: config)
      guard running.bundleIdentifier == app.bundle else { throw Problem("Browser changed.") }
      return Outcome("Sent the link to " + app.name + ".", pid: running.processIdentifier)
    }
    if case .reveal(let url) = action {
      // Resolve links first, so one inside a project can't lead somewhere else.
      guard ActionPolicy.opens(url.resolvingSymlinksInPath()),
        FileManager.default.fileExists(atPath: url.path)
      else { throw Problem("“" + url.lastPathComponent + "” isn’t there anymore. Fix its line in my memory.") }
      let isNote = url.pathExtension == "md"
      if isNote { Mind.show(url) } else { NSWorkspace.shared.open(url) }
      for _ in 0..<20 {
        try await Task.sleep(for: .milliseconds(60))
        if let front = NSWorkspace.shared.frontmostApplication, isNote || front.bundleIdentifier == "com.apple.finder" {
          return Outcome("Opened " + url.deletingPathExtension().lastPathComponent + ".", pid: front.processIdentifier)
        }
      }
      return Outcome("Opened " + url.deletingPathExtension().lastPathComponent + ".")
    }
    guard let state = request.state else { throw Problem("No window selected.") }
    switch action {
    case .key, .click, .pick, .send: return try await handle(request, state)
    default: break
    }
    // Until the press itself, nothing has happened.
    switch action {
    case .press, .menu: acted = false
    default: break
    }
    try state.validate()
    let win = state.window
    switch action {
    case .press(let id), .focus(let id):
      guard var item = state.entries.first(where: { $0.info.id == id }) else {
        throw Problem("Control not found.")
      }
      // Send moves down as the text above it grows. With one button of that name it is still the
      // same one. In a list of Delete buttons it might not be, so there it has to stay put.
      if item.info.label != ViewState.unnamed, !item.info.label.isEmpty, let now = item.element.bounds,
        state.entries.filter({ $0.info.label == item.info.label }).count == 1
      {
        item.rect = now
      }
      try state.validate(item)
      if case .focus = action {
        guard item.element.settable("AXFocused"),
          AXUIElementSetAttributeValue(item.element, "AXFocused" as CFString, kCFBooleanTrue)
            == .success
        else { throw Problem("This app declined focus.") }
        try await Task.sleep(for: .milliseconds(100))
        guard let current = state.target.app.element("AXFocusedUIElement"),
          CFEqual(current, item.element)
        else { throw Problem("Couldn’t verify the focused field.") }
        return Outcome("Focused “" + item.info.label + "”.")
      }
      guard item.canPress(in: state.target.bundle), item.link.map(ActionPolicy.safeWebsite) ?? true
      else { throw Problem("That control can’t be pressed safely.") }
      // A slow app can report a failure for a press that did arrive.
      acted = true
      guard AXUIElementPerformAction(item.element, kAXPressAction as CFString) == .success
      else { throw Problem("The app didn’t confirm that press. Look before pressing it again.") }
      if state.target.behind { return await seen(item, in: state) }
      return Outcome("Sent a press to “" + item.info.label + "”.")
    case .dictate:
      guard let box = request.box else { throw Problem("Missing text box.") }
      try state.validate(box, matchFrame: false)
      try await focus(box, in: state)
      return Outcome("Ready to type in " + state.target.name + ".")
    case .bookmark(let title):
      guard let item = request.menuItem, item.process == state.target.pid,
        item.text("AXTitle") == title, item.attr("AXEnabled") as? Bool != false,
        AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
      else { throw Problem("That bookmark changed. Ask again.") }
      return Outcome("Opened “" + title + "” in " + state.target.name + ".")
    case .menu(let command):
      let item = try state.menuItem(command)
      guard let previous = request.menuItem, CFEqual(previous, item) else {
        throw Problem("The menu changed. Ask again.")
      }
      try state.validate()
      acted = true
      guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else {
        throw Problem("The app declined the menu action.")
      }
      return Outcome("Chose " + command.rawValue + " in " + state.target.name + ".")
    case .insert(let text):
      guard let selection = request.selection else { throw Problem("Missing field.") }
      try selection.validate(state)
      let done = Outcome(selection.replacing ? "Replaced the selection." : "Inserted text.")
      let field = selection.field
      if !state.target.web {
        let before = field.text("AXValue")
        let picked = field.text("AXSelectedText")
        guard AXUIElementSetAttributeValue(field, "AXSelectedText" as CFString, text as CFString) == .success
        else { throw Problem("This field declined the text edit.") }
        if text == picked { return done }
        for _ in 0..<12 {
          if field.text("AXValue") != before { return done }
          try await Task.sleep(for: .milliseconds(30))
        }
        // Text that can't be read back can't be checked either.
        if before.isEmpty { return done }
      }
      // Web pages accept a direct edit and then ignore it, so type it with keys.
      let pen = Typist(state.target, field: field, label: field.label)
      try await pen.type(text)
      guard !pen.waiting else { throw Problem("Click back into " + state.target.name + " first.") }
      return done
    case .restore:
      guard let last = previous, last.pid == state.target.pid, CFEqual(last.window, win),
        last.after == win.bounds
      else { throw Problem("No recent move to restore in this window.") }
      try state.target.steady { try win.setRect(last.before) }
      try await Task.sleep(for: .milliseconds(220))
      guard let frame = win.bounds, abs(frame.minX - last.before.minX) < 15,
        abs(frame.minY - last.before.minY) < 15, abs(frame.width - last.before.width) < 20,
        abs(frame.height - last.before.height) < 20
      else { throw Problem("Check the restored window position.") }
      previous = nil
      return Outcome("Restored the window.")
    case .tile(let side):
      guard let current = win.bounds else { throw Problem("Window geometry unavailable.") }
      let frame = flip(current)
      guard
        let screen = NSScreen.screens.max(by: { a, b in
          let x = a.frame.intersection(frame)
          let y = b.frame.intersection(frame)
          return x.width * x.height < y.width * y.height
        })
      else { throw Problem("No display.") }
      var r = screen.visibleFrame
      if side == "left" || side == "right" {
        r.size.width = (r.width / 2).rounded(.down)
        if side == "right" { r.origin.x += r.width }
      } else if side == "center" {
        r = CGRect(
          x: r.midX - frame.width / 2, y: r.midY - frame.height / 2, width: frame.width,
          height: frame.height)
      }
      let goal = flip(r.integral)
      try state.target.steady { try win.setRect(goal) }
      try await Task.sleep(for: .milliseconds(220))
      if let moved = win.bounds { previous = (state.target.pid, win, current, moved) }
      guard let updated = win.bounds, abs(updated.midX - goal.midX) < 15,
        abs(updated.midY - goal.midY) < 15,
        abs(updated.width - goal.width) < 20, abs(updated.height - goal.height) < 20
      else { throw Problem("The app constrained its window. Check its position.") }
      return Outcome("Verified the new window position.")
    case .scroll(let direction):
      guard let rect = win.bounds,
        let event = CGEvent(
          scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
          wheel1: Int32(direction * 420 * min(max(request.amount, 1), 10)), wheel2: 0, wheel3: 0)
      else { throw Problem("Scroll unavailable.") }
      event.location = CGPoint(x: rect.midX, y: rect.midY)
      event.postToPid(state.target.pid)
      return Outcome("Sent a scroll to " + state.target.name + ".")
    default: throw Problem("Unsupported operation.")
    }
  }
}
