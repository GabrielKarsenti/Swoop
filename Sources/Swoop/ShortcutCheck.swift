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
    let data: [String: Bool] = [
      "microphone": session.mic, "screen": session.screen, "accessibility": session.access,
      "inputMonitoring": session.input, "fullDisk": session.fullDisk,
      "hotkeys": hotkeys.available, "hidden": !panel.isVisible,
      "autoApprove": session.autoApprove,
      "menu": item.isVisible, "tooltip": item.button?.toolTip != nil,
    ]
    try? JSONEncoder().encode(data).write(to: url, options: .atomic)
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

  /// Correct a mistake, then repeat it, using a temporary note and a recording executor.
  private func checkLearning() async -> Bool {
    let suite = "local.swoop.assistant.test." + UUID().uuidString
    let note = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".md")
    guard let prefs = UserDefaults(suiteName: suite) else { return false }
    defer {
      prefs.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: note)
    }
    prefs.set(note.path, forKey: "learningNote")
    prefs.set(true, forKey: "neverLook")
    var hits = 0
    let sample = Session(preferences: prefs) { proposal, _ in
      guard proposal.action == .open("com.google.Chrome") else { throw Problem("Wrong action.") }
      hits += 1
      return Outcome("Mock launch")
    }
    defer { sample.clear() }
    sample.autoApprove = true
    func say(_ text: String) async {
      sample.prompt = text
      sample.submit()
      await sample.job?.value
    }
    await say("open zzqx")
    guard sample.failed, hits == 0 else { return false }
    // Closing the pill must not lose what is being corrected.
    sample.clear()
    await say("no I meant open google chrome")
    guard !sample.failed, hits == 1, sample.result.contains("Learned.") else { return false }
    await say("open zzqx")
    guard !sample.failed, hits == 2 else { return false }
    await say("when I say browser open google chrome")
    guard !sample.failed, hits == 2, sample.notebook.lessons.shortcuts.count == 2 else {
      return false
    }
    await say("browser")
    guard hits == 3 else { return false }
    await say("remember that I use Fusion for CAD")
    guard sample.notebook.lessons.notes == ["I use Fusion for CAD"] else { return false }
    await say("remember that my password is fixture")
    guard sample.failed, sample.notebook.lessons.notes.count == 1 else { return false }
    await say("forget that")
    return sample.notebook.lessons.notes.isEmpty && hits == 3
  }

  /// Run the real parser, app lookup, proposal gate and queue against a
  /// private preference suite and a recording executor. No apps are launched.
  private func checkChromeFlow() async -> Bool {
    let suite = "local.swoop.assistant.test." + UUID().uuidString
    guard let prefs = UserDefaults(suiteName: suite) else { return false }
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
    else { return false }
    sample.autoApprove = false
    sample.prompt = "Open Google Chrome"
    sample.submit()
    await sample.job?.value
    guard hits == 1, sample.proposal?.action == .open("com.google.Chrome"), !sample.busy else {
      return false
    }
    sample.stop()
    sample.autoApprove = true
    sample.prompt = "Open Terminal"
    sample.submit()
    await sample.job?.value
    guard hits == 1, sample.proposal == nil, sample.failed else { return false }
    print("autoApprove=oneSimulatedLaunch reviewRestored=pass blockedApp=pass")
    return true
  }
}
