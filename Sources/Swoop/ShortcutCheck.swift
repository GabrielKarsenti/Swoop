import AppKit
import Carbon.HIToolbox
import Policy

extension AppDelegate {
  /// Refresh an existing setup report once after an upgrade, without asking for access.
  func updateSetupReport(force: Bool = false) {
    let url = Worker.root.appendingPathComponent("setup-check.json")
    if !force && !CommandLine.arguments.contains("--setup") {
      guard let executable = Bundle.main.executableURL,
        let checked = try? url.resourceValues(forKeys: [.contentModificationDateKey])
          .contentModificationDate,
        let built = try? executable.resourceValues(forKeys: [.contentModificationDateKey])
          .contentModificationDate,
        checked < built
      else { return }
    }
    session.refreshPermissions()
    let data: [String: Any] = [
      "microphone": session.mic, "screen": session.screen, "accessibility": session.access,
      "inputMonitoring": session.input, "fullDisk": session.fullDisk,
      "hotkeys": hotkeys.available, "hidden": !panel.isVisible,
      "autoApprove": session.autoApprove,
      "menu": item.isVisible, "tooltip": item.button?.toolTip != nil,
      "claude": Brain.tool != nil, "memoryNotes": session.mind.vault.notes.count,
      "memoryFolder": session.mind.folder.path,
    ]
    try? JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
      .write(to: url, options: .atomic)
  }

  /// Check the installed AppKit handlers. Events stay in this process and the mic is never started.
  func checkShortcuts() async -> Bool {
    let hidden = !panel.isVisible && item.button?.toolTip == nil && item.isVisible
    print(
      "hidden=\(!panel.isVisible) menu=\(item.isVisible) tooltip=\(item.button?.toolTip ?? "none")")
    guard hidden else { return false }
    panel.alphaValue = 0
    panel.animationBehavior = .none
    defer { hide() }
    var voice = 0
    hotkeys.onVoice = { voice += 1 }
    var activations = 0
    hotkeys.onOpen = { [weak self] in
      activations += 1
      self?.show()
    }
    let commandShift: CGEventFlags = [.maskCommand, .maskShift]
    let right = commandShift.union(ShortcutFilter.rightCommand)
    let left = commandShift.union(ShortcutFilter.leftCommand)
    func press(_ code: Int, flags: CGEventFlags = [], includeRepeat: Bool = false) -> Bool {
      guard
        let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true),
        let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false)
      else { return false }
      down.flags = flags
      up.flags = []
      let accepted = hotkeys.handleGlobal(.keyDown, down)
      var repeats = true
      if includeRepeat {
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        repeats = hotkeys.handleGlobal(.keyDown, down)
      }
      let consumed = hotkeys.handleGlobal(.keyUp, up)
      return accepted && repeats && consumed
    }
    func settle() async { try? await Task.sleep(for: .milliseconds(38)) }
    func type(_ key: Int, _ char: String, flags: NSEvent.ModifierFlags = []) {
      for kind: NSEvent.EventType in [.keyDown, .keyUp] {
        if let event = NSEvent.keyEvent(
          with: kind, location: .zero, modifierFlags: flags,
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
          context: nil, characters: char, charactersIgnoringModifiers: char,
          isARepeat: false, keyCode: UInt16(key))
        {
          NSApp.sendEvent(event)
        }
      }
    }
    func clean() -> Bool {
      !panel.isVisible && !session.recording && !session.busy && !session.isOpen
        && !session.share && !session.live && session.lastActions.isEmpty && session.prompt.isEmpty
        && session.result.isEmpty && session.proposal == nil && !reviewPanel.isShown
    }
    guard !press(kVK_ANSI_S, flags: left), !press(kVK_ANSI_S, flags: right.union(left)),
      !press(kVK_ANSI_X, flags: right), !press(kVK_Escape), !press(kVK_Space), !press(kVK_ANSI_S)
    else {
      print("Unexpected global intercept")
      return false
    }
    await settle()
    guard activations == 0, !panel.isVisible else {
      print("Unexpected activation")
      return false
    }
    print("leftCommand=pass bothCommands=pass hiddenDismissal=pass oldSpaceShortcut=pass")
    guard press(kVK_ANSI_S, flags: right, includeRepeat: true) else {
      print("Global open route failed")
      return false
    }
    await settle()
    let opened =
      panel.isVisible && panel.isKeyWindow && pill.hasTypingFocus && activations == 1 && voice == 0
    print(
      "rightCommand=\(opened) exactlyOnce=\(activations == 1) inputFocused=\(pill.hasTypingFocus)")
    guard opened, panel.frame.size == pill.bounds.size, panel.frame.width == 240,
      panel.frame.height == 36,
      panel.styleMask.contains(.nonactivatingPanel), panel.isMovable, !panel.isOpaque,
      !panel.styleMask.contains(.titled)
    else { return false }
    if let b = item.button, let w = b.window, let screen = w.screen {
      let frame = w.convertToScreen(b.convert(b.bounds, to: nil))
      guard frame.intersects(screen.frame),
        abs(panel.frame.midX - frame.midX) < 1 || panel.frame.minX <= screen.visibleFrame.minX + 7
          || panel.frame.maxX >= screen.visibleFrame.maxX - 7,
        abs(panel.frame.maxY - min(screen.visibleFrame.maxY, frame.minY) + 6) <= 1
      else { return false }
      print(
        "statusWindow=\(w.frame) button=\(w.convertToScreen(b.convert(b.bounds, to:nil))) screen=\(String(describing:w.screen?.frame)) visible=\(String(describing:w.screen?.visibleFrame))"
      )
    } else {
      return false
    }
    guard makeMenu().items.contains(where: { $0.title == "Permissions" && $0.submenu != nil })
    else { return false }
    var micClicks = 0
    pill.onVoice = { micClicks += 1 }
    pill.microphone.performClick(nil)
    guard micClicks == 1 else { return false }
    print("menu=pass microphoneButton=pass")
    let initial = panel.frame.origin
    let anchor = openingOrigin()
    guard abs(initial.x - anchor.x) <= 1, abs(initial.y - anchor.y) <= 1 else { return false }
    print("pill=\(panel.frame) anchor=\(anchor) movable=\(panel.isMovable)")
    panel.setFrameOrigin(NSPoint(x: initial.x - 35, y: initial.y - 64))
    guard panel.frame.origin != initial else { return false }
    hide()
    guard !panel.isVisible, press(kVK_ANSI_S, flags: right) else { return false }
    await settle()
    guard panel.frame.origin == initial, pill.hasTypingFocus else {
      print("Reopen lost focus")
      return false
    }
    print("dragReopen=pass")
    type(kVK_ANSI_S, "s")
    type(kVK_ANSI_E, "e")
    type(kVK_ANSI_E, "e")
    type(kVK_Space, " ")
    type(kVK_ANSI_S, "s")
    type(kVK_Space, " ")
    type(kVK_ANSI_E, "e")
    guard session.prompt == "see s e", voice == 0, !session.recording else {
      print("Ordinary typing failed")
      return false
    }
    guard press(kVK_ANSI_S, flags: right) else { return false }
    await settle()
    guard pill.hasTypingFocus, session.prompt == "see s e", voice == 0 else { return false }
    print("ordinaryTyping=pass retainedDraft=pass")
    type(kVK_Escape, "\u{1b}")
    guard clean() else {
      print("Local Escape failed")
      return false
    }
    show()
    session.busy = true
    session.recording = true
    session.lastActions = ["fixture"]
    session.share = true
    session.live = true
    session.result = "fixture"
    pill.sync()
    guard press(kVK_Escape) else { return false }
    await settle()
    guard clean() else {
      print("Global Escape failed")
      return false
    }
    show()
    session.proposal = Proposal(action: .open("com.apple.finder"), state: nil, title: "Open Finder")
    pill.sync()
    type(kVK_ANSI_X, "x", flags: [.command, .shift])
    guard clean() else {
      print("Local close during review failed")
      return false
    }
    for flags in [left, right] {
      show()
      session.busy = true
      pill.sync()
      guard press(kVK_ANSI_X, flags: flags, includeRepeat: true) else { return false }
      await settle()
      guard clean() else {
        print("Global close while busy failed")
        return false
      }
    }
    show()
    guard !pill.closeButton.isHidden, pill.closeButton.frame.midX < 28,
      pill.closeButton.frame.midY > pill.bounds.midY,
      pill.closeButton.isEnabled, pill.hasTypingFocus
    else { return false }
    pill.closeButton.performClick(nil)
    guard clean(), item.isVisible else {
      print("Close button failed")
      return false
    }
    print(
      "escape=pass bothCmdShiftX=pass reviewDismissal=pass topLeftClose=pass sessionCleared=pass")
    guard await checkAnswerBox() else {
      print("Answer box failed")
      return false
    }
    print("answerBox=pass")
    guard await checkListening(), await checkQueue() else {
      print("Always-on listening failed")
      return false
    }
    print("alwaysOnMic=pass keyboardReturned=pass escapeTwice=pass queue=pass")
    if let chrome = AppInventory.identify(URL(fileURLWithPath: "/Applications/Google Chrome.app")) {
      let proposal = session.launch(chrome)
      guard proposal.decision.disposition(autoApprove: true) == .run(approved: true),
        proposal.decision.disposition(autoApprove: false) == .review
      else { return false }
      guard await checkChromeFlow() else {
        print("Chrome flow failed")
        return false
      }
      print("ChromeRouting=pass autoApproveSetting=\(session.autoApprove) noLaunch=true")
      guard await checkLearning() else {
        print("Learning failed")
        return false
      }
      print("learning=pass")
    }
    print("PASS")
    return true
  }

  /// Drive the real pill and box with fixture text. No model runs.
  private func checkAnswerBox() async -> Bool {
    let box = answerBox
    box.panel.alphaValue = 0
    defer { box.panel.alphaValue = 1 }
    func settle() async { try? await Task.sleep(for: .milliseconds(60)) }
    func open(_ result: String, answered: Bool) async {
      show()
      session.prompt = "Fixture question"
      pill.endEditing()
      session.answered = answered
      session.result = result
      await settle()
    }
    let long = String(repeating: "A fixture sentence that needs more than one line. ", count: 60)
    await open(long, answered: true)
    guard box.panel.isVisible, box.panel.parent === panel, box.message == long,
      box.panel.frame.maxY == panel.frame.minY - 6,
      box.panel.frame.height == PillLayout.answerLimit, box.height > PillLayout.answerLimit
    else { return false }
    // Asking again removes the previous answer.
    show()
    await settle()
    guard !box.panel.isVisible, box.message.isEmpty, pill.hasTypingFocus else { return false }
    await open("144", answered: true)
    guard box.panel.isVisible, box.message == "144" else { return false }
    hide()
    guard !box.panel.isVisible, box.message.isEmpty, session.result.isEmpty else { return false }
    await open("Opened Finder.", answered: false)
    guard !box.panel.isVisible else { return false }
    hide()
    await open(long, answered: false)
    guard box.panel.isVisible, box.message == long else { return false }
    hide()
    show()
    pill.endEditing()
    session.failed = true
    session.status = "Review a long error that would otherwise be cut off in the bar."
    await settle()
    let shown = box.panel.isVisible && box.message == session.status
    session.failed = false
    hide()
    return shown && !box.panel.isVisible && box.message.isEmpty
  }

  /// The pill while the mic is on, without starting the mic.
  private func checkListening() async -> Bool {
    func settle() async { try? await Task.sleep(for: .milliseconds(60)) }
    func escape() -> Bool {
      var handled = false
      for down in [true, false] {
        if let event = CGEvent(
          keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: down)
        {
          event.flags = []
          handled = hotkeys.handleGlobal(down ? .keyDown : .keyUp, event) || handled
        }
      }
      return handled
    }
    show()
    await settle()
    guard panel.isKeyWindow else {
      print("The pill didn’t take the keyboard")
      return false
    }
    session.recording = true
    yieldKeyboard()
    await settle()
    guard panel.isVisible, !panel.isKeyWindow, !pill.hasTypingFocus else {
      print("The pill kept the keyboard")
      return false
    }
    session.heard = "open claude and"
    await settle()
    guard pill.accessibilityLabel() == "open claude and", pill.microphone.activity == .recording
    else {
      print("Heard text missing · \(pill.accessibilityLabel() ?? "none")")
      return false
    }
    // An answer stays readable while the mic is on.
    session.heard = ""
    session.answered = true
    session.result = "144"
    await settle()
    guard answerBox.panel.isVisible, answerBox.message == "144",
      pill.microphone.activity == .recording
    else {
      print("No answer while listening")
      return false
    }
    // Stopping an action keeps the mic. One Escape belongs to the other app, two close Swoop.
    session.busy = true
    session.cancelAction("Stopped. Still listening.")
    guard session.recording, !session.busy, panel.isVisible else {
      print("Stopping an action stopped the mic")
      return false
    }
    guard !escape() else {
      print("One Escape was taken from the other app")
      return false
    }
    await settle()
    guard panel.isVisible, escape() else {
      print("Two Escapes were ignored")
      return false
    }
    await settle()
    guard !panel.isVisible, !session.recording else {
      print("Two Escapes left Swoop open")
      return false
    }
    return true
  }

  /// Speech events in, actions out, with a recording executor. Nothing opens or types.
  private func checkQueue() async -> Bool {
    // macOS keeps an empty settings file for every name, so the checks reuse three of them.
    let suite = "local.swoop.assistant.test.one"
    let note = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".md")
    guard let prefs = UserDefaults(suiteName: suite) else { return false }
    prefs.removePersistentDomain(forName: suite)
    defer {
      prefs.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: note)
    }
    prefs.set(note.path, forKey: "learningNote")
    prefs.set(true, forKey: "neverLook")
    var ran = [SwoopAction]()
    let sample = Session(preferences: prefs) { proposal, _ in
      ran.append(proposal.action)
      return Outcome("Mock")
    }
    defer { sample.clear() }
    sample.autoApprove = true
    sample.recording = true
    let finder = SwoopAction.open("com.apple.finder")
    func hear(_ events: [Heard]) async {
      sample.take(events)
      while sample.pumping != nil { try? await Task.sleep(for: .milliseconds(10)) }
    }
    // The early step runs once, and the finished sentence doesn't repeat it.
    await hear([.early([.action(finder)])])
    guard ran == [finder] else {
      print("Queue step 1 · ran=\(ran.count) \(sample.status) · \(sample.result)")
      return false
    }
    await hear([.command("open finder and what time is it", done: [.action(finder)])])
    guard ran == [finder], !sample.failed, sample.result.hasPrefix("It’s ") else {
      print("Queue step 2 · ran=\(ran.count) \(sample.status) · \(sample.result)")
      return false
    }
    // When the app can't open, nothing is typed anywhere and the mic stays on.
    await hear([.early([.app("zzqx")]), .write([], field: "prompt"), .text("hello"), .pause])
    guard ran == [finder], sample.typist == nil, sample.failed, sample.lostBox, sample.recording
    else {
      print("Queue step 3 · ran=\(ran.count) \(sample.status) · \(sample.result)")
      return false
    }
    // It is on the list to work on, and the rewording that works is offered.
    guard sample.notebook.lessons.misses == ["open zzqx"] else {
      print("Queue step 4 · misses=\(sample.notebook.lessons.misses) earlier=\(sample.earlier?.text ?? "nil") \(sample.earlier?.outcome ?? "") goal=\(sample.goal) ran=\(ran.count) \(sample.status) · \(sample.result)")
      return false
    }
    await hear([.command("open finder", done: [])])
    guard ran == [finder, finder], sample.result.contains("learn that") else {
      print("Queue step 5 · ran=\(ran.count) \(sample.status) · \(sample.result)")
      return false
    }
    await hear([.command("learn that", done: [])])
    guard sample.notebook.lessons.misses.isEmpty,
      sample.notebook.lessons.shortcuts == [.init(said: "open zzqx", command: "open finder")]
    else {
      print("Queue step 6 · ran=\(ran.count) \(sample.status) · \(sample.result)")
      return false
    }
    await hear([.command("what time is it", done: [])])
    return sample.result.hasPrefix("It’s ") && sample.recording
  }

  /// Correct a mistake, then repeat it, using a temporary note and a recording executor.
  private func checkLearning() async -> Bool {
    let suite = "local.swoop.assistant.test.two"
    let note = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".md")
    let memory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    guard let prefs = UserDefaults(suiteName: suite) else { return false }
    prefs.removePersistentDomain(forName: suite)
    defer {
      prefs.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: note)
      try? FileManager.default.removeItem(at: memory)
    }
    prefs.set(note.path, forKey: "learningNote")
    prefs.set(memory.path, forKey: "memoryFolder")
    prefs.set(true, forKey: "neverLook")
    var hits = 0
    let sample = Session(preferences: prefs) { proposal, _ in
      guard proposal.action == .open("com.google.Chrome") else { throw Problem("Wrong action.") }
      hits += 1
      return Outcome("Mock launch")
    }
    defer { sample.clear() }
    sample.autoApprove = true
    // Learning has to work on this Mac alone.
    sample.thinks = false
    func lost(_ step: Int) -> Bool {
      print("learning step \(step): hits=\(hits) failed=\(sample.failed) · " + sample.status + " · " + sample.result)
      return false
    }
    func say(_ text: String) async {
      sample.prompt = text
      sample.submit()
      await sample.job?.value
    }
    await say("open zzqx")
    guard sample.failed, hits == 0 else { return lost(1) }
    // Closing the pill must not lose what is being corrected.
    sample.clear()
    await say("no I meant open google chrome")
    guard !sample.failed, hits == 1, sample.result.contains("Learned.") else { return lost(2) }
    await say("open zzqx")
    guard !sample.failed, hits == 2 else { return lost(3) }
    await say("when I say browser open google chrome")
    guard !sample.failed, hits == 2, sample.notebook.lessons.shortcuts.count == 2 else {
      return lost(9)
    }
    await say("browser")
    guard hits == 3 else { return lost(4) }
    await say("remember that I use Fusion for CAD")
    guard sample.notebook.lessons.notes == ["I use Fusion for CAD"] else { return lost(5) }
    await say("remember that my password is fixture")
    guard sample.failed, sample.notebook.lessons.notes.count == 1 else { return lost(6) }
    await say("forget that")
    return sample.notebook.lessons.notes.isEmpty && hits == 3
  }

  /// Run the real parser, app lookup, proposal gate and queue against a
  /// private preference suite and a recording executor. No apps are launched.
  private func checkChromeFlow() async -> Bool {
    let suite = "local.swoop.assistant.test.three"
    guard let prefs = UserDefaults(suiteName: suite) else { return false }
    prefs.removePersistentDomain(forName: suite)
    defer { prefs.removePersistentDomain(forName: suite) }
    var hits = 0
    let sample = Session(preferences: prefs) { proposal, approved in
      guard proposal.action == .open("com.google.Chrome"), approved,
        proposal.decision.authorized(approved: approved, age: proposal.age)
      else { throw Problem("Unexpected simulated launch.") }
      hits += 1
      return Outcome("Mock launch")
    }
    defer { sample.clear() }
    sample.autoApprove = true
    sample.prompt = "Open Google Chrome"
    sample.submit()
    await sample.job?.value
    guard hits == 1, sample.proposal == nil, !sample.busy, !sample.failed,
      sample.result == "Mock launch"
    else {
      print("launch: hits=\(hits) busy=\(sample.busy) failed=\(sample.failed) · " + sample.status + " · " + sample.result)
      return false
    }
    sample.autoApprove = false
    sample.prompt = "Open Google Chrome"
    sample.submit()
    await sample.job?.value
    guard hits == 1, sample.proposal?.action == .open("com.google.Chrome"), !sample.busy else {
      print("review: hits=\(hits) busy=\(sample.busy) · " + sample.status + " · " + sample.result)
      return false
    }
    sample.stop()
    sample.autoApprove = true
    sample.prompt = "Open Terminal"
    sample.submit()
    await sample.job?.value
    guard hits == 1, sample.proposal == nil, sample.failed, sample.status.contains("off limits") else {
      print("blocked: hits=\(hits) failed=\(sample.failed) · " + sample.status + " · " + sample.result)
      return false
    }
    print("autoApprove=oneSimulatedLaunch reviewRestored=pass blockedApp=pass")
    return true
  }
}
