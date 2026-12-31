import AppKit
import Carbon.HIToolbox
import Policy

extension AppDelegate {
  /// Refresh an existing setup report once after an upgrade, without asking for access.
  func updateSetupReport(force: Bool = false) {
    #if LAB
      // The report is about the installed app, and Tools/update compares permissions with it.
      if Lab.isOn { return }
    #endif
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
      "autoApprove": session.autoApprove, "access": Access.switches.filter { session.reach.contains($0.access) }.map(\.title),
      "menu": item.isVisible, "tooltip": item.button?.toolTip != nil,
      "claude": ClaudeEngine.tool != nil, "memoryNotes": session.mind.vault.notes.count,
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
    if CommandLine.arguments.contains("--closing") { return await checkClosing() }
    if CommandLine.arguments.contains("--asking") { return await checkAsking() }
    panel.animationBehavior = .none
    // The same for everyone, whatever this person chose. Nothing is saved.
    Access.use([])
    hotkeys.opener = .rightCommand
    defer {
      hide()
      Access.use(session.reach)
      hotkeys.opener = opener
    }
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
      // As if they came from the keyboard and not from Swoop.
      for event in [down, up] { event.setIntegerValueField(.eventSourceUnixProcessID, value: 0) }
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
    guard let area = panel.screen?.visibleFrame, abs(panel.frame.midX - area.midX) < 1, abs(panel.frame.minY - area.minY - 28) < 1
    else {
      print("The box opened at \(panel.frame)")
      return false
    }
    guard makeMenu().items.contains(where: { $0.title == "Permissions" && $0.submenu != nil })
    else { return false }
    var micClicks = 0
    pill.onVoice = { micClicks += 1 }
    pill.microphone.performClick(nil)
    guard micClicks == 1 else { return false }
    print("menu=pass microphoneButton=pass")
    // Put somewhere else, it opens there next time, also for what it says by itself.
    let initial = panel.frame.origin
    let moved = NSPoint(x: area.minX + 90, y: area.maxY - 200)
    pull(CGSize(width: moved.x - initial.x, height: moved.y - initial.y))
    guard panel.frame.origin != initial else { return false }
    try? await Task.sleep(for: .milliseconds(260))
    hide()
    guard !panel.isVisible, press(kVK_ANSI_S, flags: right) else { return false }
    await settle()
    guard abs(panel.frame.minX - moved.x) < 1, abs(panel.frame.minY - moved.y) < 1, pill.hasTypingFocus else {
      print("Reopened at \(panel.frame) instead of \(moved)")
      return false
    }
    let middle = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
    hide()
    present()
    await settle()
    guard hypot(panel.frame.midX - middle.x, panel.frame.midY - middle.y) < 2, !panel.isKeyWindow else {
      print("It came up at \(panel.frame), not around \(middle)")
      return false
    }
    hide()
    guard press(kVK_ANSI_S, flags: right) else { return false }
    await settle()
    resetSpot()
    guard abs(panel.frame.minX - initial.x) < 1, abs(panel.frame.minY - initial.y) < 1 else { return false }
    voice = 0
    print("oneBox=pass rememberedPlace=pass")
    guard await checkDragging() else {
      print("Dragging failed")
      return false
    }
    print("dragAnywhere=pass clicksStayClicks=pass answerComesAlong=pass")
    guard await checkClosing() else {
      print("Pressing the buttons failed")
      return false
    }
    print("realPresses=pass topClosesAnswer=pass bottomHidesAll=pass")
    show()
    await settle()
    voice = 0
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
    // Something runs. One Escape only takes the box away, also when the panel has the keyboard. Two end it.
    for local in [true, false] {
      func escape() -> Bool {
        if local, panel.isVisible { type(kVK_Escape, "\u{1b}") } else if !press(kVK_Escape) { return false }
        return true
      }
      show()
      session.busy = true
      pill.sync()
      guard escape() else { return false }
      await settle()
      guard !panel.isVisible, session.busy else {
        print("One Escape didn’t leave it running: visible=\(panel.isVisible) busy=\(session.busy)")
        return false
      }
      try? await Task.sleep(for: .milliseconds(600))
      guard !press(kVK_Escape), session.busy else {
        print("A late Escape was taken")
        return false
      }
      show()
      guard escape(), escape() else {
        print("The second Escape was passed on")
        return false
      }
      await settle()
      guard clean() else {
        print("Two Escapes didn’t stop it")
        return false
      }
    }
    print("escapeOnceGoesOn=pass escapeTwiceStops=pass")
    show()
    session.busy = true
    session.recording = true
    session.lastActions = ["fixture"]
    session.share = true
    session.live = true
    session.result = "fixture"
    pill.sync()
    // While Swoop listens, Escape goes to typing. The next one closes it.
    guard press(kVK_Escape) else { return false }
    await settle()
    guard panel.isVisible, !session.recording, pill.hasTypingFocus, press(kVK_Escape) else {
      print("Escape didn’t go from talking to typing: \(place) focus=\(pill.hasTypingFocus) visible=\(panel.isVisible)")
      return false
    }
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
    guard await checkAsking() else {
      print("The buttons for a step that waits failed")
      return false
    }
    print("asking=pass")
    guard await checkNotices() else {
      print("Notices failed")
      return false
    }
    print("noticesLeave=pass answersStay=pass closeButton=pass ownSettings=pass")
    guard await checkControl() else {
      print("Control failed")
      return false
    }
    print("controlTwice=pass controlHold=pass controlShortcuts=pass fnLeftAlone=pass leavesWhileWorking=pass")
    guard await checkKeys() else {
      print("Keystroke learning failed")
      return false
    }
    print("typedKeys=pass passwordPrompts=pass")
    guard await checkTyping() else {
      print("Typing while working failed")
      return false
    }
    print("growingBar=pass typingWhileWorking=pass")
    guard await checkPaste() else {
      print("Pasting pictures failed")
      return false
    }
    print("pastedPictures=pass")
    guard await checkListening(), await checkQueue() else {
      print("Always-on listening failed")
      return false
    }
    print("alwaysOnMic=pass keyboardReturned=pass escapeToTyping=pass queue=pass")
    guard await checkHub() else {
      print("Swoop’s window failed")
      return false
    }
    print("window=pass openByAsking=pass switches=pass history=pass")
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

  /// Takes hold of the box, moves the mouse this far and lets go, through the real event handling.
  private func pull(_ way: CGSize, on window: SwoopPanel? = nil, steps: Int = 8) {
    let window = window ?? panel!
    let start = NSPoint(x: window.frame.midX, y: window.frame.midY)
    let top = NSScreen.screens[0].frame.maxY
    func event(_ type: CGEventType, _ share: Double) -> NSEvent? {
      let spot = CGPoint(x: start.x + way.width * share, y: top - start.y - way.height * share)
      return CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: spot, mouseButton: .left).flatMap(NSEvent.init(cgEvent:))
    }
    guard let down = event(.leftMouseDown, 0), let up = event(.leftMouseUp, 1) else { return }
    for i in 1...steps { if let move = event(.leftMouseDragged, Double(i) / Double(steps)) { NSApp.postEvent(move, atStart: false) } }
    NSApp.postEvent(up, atStart: false)
    window.sendEvent(down)
  }
  private func checkDragging() async -> Bool {
    func settle() async { try? await Task.sleep(for: .milliseconds(320)) }
    defer {
      hide()
      resetSpot()
    }
    show()
    resetSpot()
    guard let area = panel.screen?.visibleFrame else { return false }
    pill.endEditing()
    session.prompt = "Fixture question"
    session.answered = true
    session.result = String(repeating: "A fixture sentence for the box that needs a few lines. ", count: 6)
    await settle()
    // To every edge and corner, and back to the middle. It ends up whole on the screen each time.
    for (x, y) in [(-1.0, 1.0), (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (0, 0)] {
      let goal = NSPoint(x: area.midX + x * area.width * 0.6, y: area.midY + y * area.height * 0.6)
      pull(CGSize(width: goal.x - panel.frame.midX, height: goal.y - panel.frame.midY))
      await settle()
      let box = panel.frame, answer = answerBox.panel.frame
      guard area.contains(box), area.contains(answer), !box.intersects(answer) else {
        print("Dragged to \(x), \(y) it is at \(box) with the answer at \(answer)")
        return false
      }
      let near = (x == 0 || abs((x < 0 ? box.minX - area.minX : area.maxX - box.maxX)) < 90) && (y == 0 || abs(y < 0 ? box.minY - area.minY : area.maxY - box.maxY) < 40)
      guard near else {
        print("Dragged to \(x), \(y) it stopped at \(box)")
        return false
      }
    }
    // The answer takes the box along.
    let before = panel.frame.origin
    pull(CGSize(width: 0, height: 90), on: answerBox.panel)
    await settle()
    guard abs(panel.frame.minY - before.y - 90) < 2 else {
      print("The answer moved the box from \(before) to \(panel.frame.origin)")
      return false
    }
    // Two points is a click. It doesn't move, and the box is ready for typing.
    let still = panel.frame.origin
    pull(CGSize(width: 1, height: 1))
    await settle()
    return panel.frame.origin == still
  }
  /// Presses the buttons the way a hand does: through the window's own events, while the mouse may
  /// slip a little before it lets go. `performClick` alone once hid that no press arrived.
  /// `byHand` makes it look like the person's own, which carries no process ID.
  private func click(_ button: NSButton, slip: CGFloat, byHand: Bool = false) async {
    guard let window = button.window else { return }
    let spot = window.convertPoint(toScreen: button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil))
    func post(_ kind: NSEvent.EventType, _ share: CGFloat) {
      let place = window.convertPoint(fromScreen: NSPoint(x: spot.x + slip * share, y: spot.y))
      var event = NSEvent.mouseEvent(
        with: kind, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
      if byHand, let copy = event?.cgEvent?.copy() {
        copy.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        event = NSEvent(cgEvent: copy)
      }
      if let event { NSApp.postEvent(event, atStart: false) }
    }
    post(.leftMouseDown, 0)
    for i in 1...3 {
      try? await Task.sleep(for: .milliseconds(10))
      post(.leftMouseDragged, CGFloat(i) / 3)
    }
    try? await Task.sleep(for: .milliseconds(10))
    post(.leftMouseUp, 1)
    try? await Task.sleep(for: .milliseconds(260))
  }
  /// The buttons that close things, in every state.
  private func checkClosing() async -> Bool {
    func settle(_ ms: Int = 80) async { try? await Task.sleep(for: .milliseconds(ms)) }
    let normal = noticeTime
    noticeTime = 60
    defer {
      noticeTime = normal
      hide()
      resetSpot()
    }
    enum State: CaseIterable { case answered, typing, key, asking, failed, busy, hosted }
    let request = "Open my other profile and go to the site I had open there, then put on the game I was watching before"
    let answer = String(repeating: "A fixture sentence for the box that needs a few lines. ", count: 5)
    func open(_ state: State) async {
      hide()
      if state == .hosted {
        host()
        showHosted()
      } else {
        show()
      }
      pill.endEditing()
      if state == .answered {
        // As after a click somewhere else: the keyboard is with another app.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
      }
      session.prompt = request
      session.answered = state != .failed
      session.failed = state == .failed
      session.status = answer
      // A new request has cleared the last answer by the time a step waits.
      if state != .failed, state != .asking { session.result = answer }
      if state == .busy { session.busy = true }
      if state == .asking { session.proposal = Proposal(action: .open("com.apple.finder"), state: nil, title: "Open Finder") }
      if state == .typing { pill.beginEditing() }
      pill.sync()
      await settle()
    }
    for state in State.allCases {
      for slip in [0.0, 7] {
        await open(state)
        guard panel.isVisible else { return false }
        if answerBox.panel.isVisible {
          await click(answerBox.closeButton, slip: slip)
          guard !answerBox.panel.isVisible, panel.isVisible, session.result.isEmpty, session.proposal == nil else {
            print("\(state), \(Int(slip)) points: the answer’s button left box \(panel.isVisible), answer \(answerBox.panel.isVisible)")
            return false
          }
          await open(state)
        } else if state != .failed {
          print("\(state): there was no answer to close")
          return false
        }
        await click(pill.closeButton, slip: slip)
        guard !panel.isVisible, !answerBox.panel.isVisible, session.result.isEmpty, !session.busy, session.proposal == nil else {
          print("\(state), \(Int(slip)) points: the box’s button left box \(panel.isVisible), answer \(answerBox.panel.isVisible)")
          return false
        }
      }
    }
    // The other buttons work the same way.
    show()
    let voice = pill.onVoice
    var presses = 0
    pill.onVoice = { presses += 1 }
    await click(pill.microphone, slip: 4)
    pill.onVoice = voice
    guard presses == 1 else {
      print("The microphone’s button was pressed \(presses) times")
      return false
    }
    // Farther than a slip, and the box moves instead.
    await open(.answered)
    let before = panel.frame.minX
    await click(pill.closeButton, slip: 60)
    guard panel.isVisible, abs(panel.frame.minX - before - 60) < 2 else {
      print("Dragged by its button, the box went from \(before) to \(panel.frame.minX)")
      return false
    }
    return true
  }
  /// Reports leave by themselves, and what is for reading stays until it is closed.
  private func checkNotices() async -> Bool {
    func settle(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }
    let normal = noticeTime
    noticeTime = 0.3
    defer {
      noticeTime = normal
      hide()
    }
    func open(_ result: String, answered: Bool, typing: Bool = false) async {
      hide()
      show()
      if !typing { pill.endEditing() }
      session.question = "Fixture request"
      session.answered = answered
      session.result = result
      await settle()
    }
    for (text, answered) in [("Opened Messages", false), ("Sent the prompt.", true)] {
      await open(text, answered: answered)
      guard panel.isVisible, session.result == text else { return false }
      await settle(500)
      guard !panel.isVisible, !answerBox.panel.isVisible, session.result.isEmpty else {
        print("“\(text)” stayed")
        return false
      }
    }
    // The box is being typed in: only the report goes.
    await open("Opened Messages", answered: false, typing: true)
    await settle(500)
    guard panel.isVisible, session.result.isEmpty, pill.hasTypingFocus, lingering else {
      print("The box left while it was typed in")
      return false
    }
    for text in ["- Milk\n- Eggs\n- Bread", "Which one do you mean?", "144"] {
      await open(text, answered: true)
      await settle(500)
      guard answerBox.panel.isVisible, session.result == text else {
        print("“\(text)” went away")
        return false
      }
    }
    // The close button sits in the top left corner. The box stays, with a button of its own.
    let button = answerBox.closeButton
    guard button.frame.maxX < 34, button.frame.midY > answerBox.surface.bounds.height - 30, !button.isHidden else { return false }
    button.performClick(nil)
    await settle()
    guard !answerBox.panel.isVisible, panel.isVisible, session.result.isEmpty else {
      print("The answer didn’t close by itself")
      return false
    }
    await open("- Milk\n- Eggs", answered: true, typing: true)
    pill.write("and how much")
    await settle()
    button.performClick(nil)
    await settle()
    guard !answerBox.panel.isVisible, panel.isVisible, pill.typed == "and how much" else {
      print("Closing the answer lost what was typed")
      return false
    }
    // An alarm waits for the person.
    hide()
    present()
    session.announce("Done with the oven.")
    await settle(500)
    guard panel.isVisible, session.result == "Done with the oven." else { return false }
    // Every name Claude may use belongs to a real switch, and asking flips it.
    // Unlocking and other apps' requests have no name on purpose, so only the person can turn them on. Two more are only in the window.
    let ids = Set(settings.map(\.id)).subtracting(["unlock", "ask", "trust", "shared", "barWords"])
    guard ids == Set(OwnSetting.allCases.map(\.rawValue)) else {
      print("Switches without a name: \(ids.symmetricDifference(OwnSetting.allCases.map(\.rawValue)))")
      return false
    }
    let words = session.polishes
    defer { session.polishes = words }
    hide()
    show()
    session.enter("turn \(words ? "off" : "on") clean up what I say to type")
    for _ in 0..<40 where session.polishes == words { await settle(50) }
    guard session.polishes != words, session.result.contains("Clean up what I say") else {
      print("Asking didn’t change the switch · \(session.status) · \(session.result)")
      return false
    }
    return change(.polish, to: !words).contains("already")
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
      box.panel.frame.minY == panel.frame.maxY + 6,
      box.panel.frame.height == PillLayout.answerLimit, box.height > PillLayout.answerLimit
    else { return false }
    // The answer stays up while the next request is typed.
    show()
    await settle()
    guard box.panel.isVisible, box.message == long, pill.hasTypingFocus else {
      print("The answer went away too early")
      return false
    }
    let still = box.panel.frame
    pill.write("And what about the other one, does it need the same thing or something else?")
    await settle()
    guard box.panel.isVisible, panel.frame.width == PillLayout.wide, abs(box.panel.frame.minX - still.minX) < 1 else {
      print("The answer moved from \(still) to \(box.panel.frame)")
      return false
    }
    // Lines that can finish on one row do, and short ones stay in a small box.
    hide()
    let sample = "- Plan the picnic by the lake for everyone (9 min ago)\n- Short one"
    await open(sample, answered: true)
    guard box.panel.frame.width > PillLayout.answerWidth, box.height < 70, box.message == sample else {
      print("The box is \(box.panel.frame.size) with text \(box.height)")
      return false
    }
    hide()
    // A short report leaves its place in the bar to the next request.
    await open("Opened Finder.", answered: false)
    show()
    await settle()
    guard !box.panel.isVisible, pill.hasTypingFocus, session.result == "Opened Finder." else { return false }
    hide()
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
    // A short problem fits in the bar, which grows for it. A long one goes in the box.
    session.status = "Review an error that takes two lines in the bar but no more than that."
    await settle()
    let fits = !box.panel.isVisible && panel.frame.width == PillLayout.wide && panel.frame.height > 36
    session.status = String(repeating: "Review a long error that would otherwise be cut off. ", count: 9)
    await settle()
    let shown = fits && box.panel.isVisible && box.message == session.status
    session.failed = false
    hide()
    return shown && !box.panel.isVisible && box.message.isEmpty
  }

  /// The buttons under a step that waits for a yes. Nothing is ever approved for real.
  private func checkAsking() async -> Bool {
    let box = answerBox
    let answer = box.onAnswer
    box.panel.alphaValue = 0
    defer {
      box.panel.alphaValue = 1
      box.onAnswer = answer
      session.visit = nil
      hide()
    }
    func settle(_ time: Int = 60) async { try? await Task.sleep(for: .milliseconds(time)) }
    func ask(_ yes: Assent?, _ details: String) async -> Proposal {
      let request = Proposal(action: .open("com.apple.finder"), state: nil, title: "Open Finder", details: details, yes: yes)
      session.proposal = request
      pill.sync()
      await settle()
      return request
    }
    var pressed = [String]()
    box.onAnswer = { pressed.append($0.id.uuidString + " \($1)") }
    let long = String(repeating: "A line of a message that waits to be sent.\n", count: 60)
    show()
    pill.endEditing()
    for (yes, label) in [(nil, "Do It"), (.act, "Do It"), (.send, "Send"), (.delete, "Delete"), (.pay, "Pay")] as [(Assent?, String)] {
      for details in ["", "Made-up details.", long] {
        pressed = []
        let request = await ask(yes, details)
        let scroll = box.surface.subviews.compactMap { $0 as? NSScrollView }.first
        let words = scroll?.frame ?? .infinite
        let buttons = [box.yesButton, box.noButton]
        guard box.panel.isVisible, box.request?.id == request.id, box.yesButton.title == label, box.noButton.title == "Cancel",
          box.message.hasPrefix("Open Finder"), details.isEmpty || box.message.contains(details),
          buttons.allSatisfy({ !$0.isHidden && box.surface.bounds.contains($0.frame) && !$0.frame.intersects(words) }),
          !box.yesButton.frame.intersects(box.noButton.frame), words.height > 24,
          let scroll, let text = scroll.documentView, abs(text.frame.width - scroll.contentSize.width) < 1,
          box.panel.frame.height <= PillLayout.answerLimit
        else {
          print("\(label): the box is \(box.panel.frame.size) with words \(words) and buttons \(buttons.map(\.frame))")
          return false
        }
        // The same step again in a moment, and then a click that was already on its way.
        let next = await ask(yes, details)
        box.yesButton.performClick(nil)
        guard pressed.isEmpty else {
          print("\(label) was pressed before it could be read")
          return false
        }
        await settle(450)
        box.yesButton.performClick(nil)
        box.noButton.performClick(nil)
        guard pressed == [next.id.uuidString + " true", next.id.uuidString + " false"] else {
          print("\(label) gave \(pressed)")
          return false
        }
      }
    }
    // The person's own click is known as one after it went through the window, and an app's isn't.
    box.onAnswer = { pressed.append("\($1) \(Self.isByHand(NSApp.currentEvent))") }
    for (slip, byHand) in [(0.0, true), (7, true), (0, false), (7, false)] {
      _ = await ask(.act, "")
      await settle(450)
      pressed = []
      await click(box.yesButton, slip: slip, byHand: byHand)
      await click(box.noButton, slip: slip, byHand: byHand)
      guard pressed == ["true \(byHand)", "false \(byHand)"] else {
        print("Clicked with \(Int(slip)) points of slip, by hand \(byHand), the buttons gave \(pressed)")
        return false
      }
    }
    // No means no, and an old button does nothing to a new step.
    box.onAnswer = answer
    let old = await ask(.act, "")
    let new = await ask(.act, "")
    decide(old, true)
    guard session.proposal?.id == new.id else { return false }
    box.noButton.performClick(nil)
    await settle()
    guard session.proposal == nil, !session.busy, box.yesButton.isHidden || !box.panel.isVisible else {
      print("Cancel didn’t end the step")
      return false
    }
    // Another app asked for it, and then its click comes.
    func made(_ sender: Int64, after wait: Double = 0) -> NSEvent? {
      let event = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left)
      event?.setIntegerValueField(.eventSourceUnixProcessID, value: sender)
      event?.timestamp = UInt64((ProcessInfo.processInfo.systemUptime - wait) * 1e9)
      return event.flatMap { NSEvent(cgEvent: $0) }
    }
    guard Self.isByHand(made(0)), !Self.isByHand(made(4321)), !Self.isByHand(made(0, after: 5)), !Self.isByHand(nil) else {
      print("A person’s click and an app’s click look the same: \(Self.isByHand(made(0))) \(Self.isByHand(made(4321))) \(Self.isByHand(made(0, after: 5)))")
      return false
    }
    session.visit = Visit(name: "Claude")
    let asked = await ask(.act, "")
    await settle(450)
    guard box.message.hasPrefix("Claude asked for this: Open Finder") else { return false }
    box.yesButton.performClick(nil)
    await settle()
    guard session.proposal?.id == asked.id, !session.busy else {
      print("An app could say yes to its own step")
      return false
    }
    session.visit = nil
    session.stop()
    return session.proposal == nil
  }

  /// Pictures on a clipboard of its own, so the user's stays as it is.
  private func checkPaste() async -> Bool {
    func settle() async { try? await Task.sleep(for: .milliseconds(60)) }
    let board = NSPasteboard(name: .init("local.swoop.assistant.check"))
    defer {
      board.releaseGlobally()
      hide()
    }
    func picture(_ side: Int) -> Data {
      let area = CGContext(
        data: nil, width: side * 2, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      return NSBitmapImageRep(cgImage: area.makeImage()!).representation(using: .png, properties: [:])!
    }
    show()
    board.clearContents()
    board.setData(picture(1200), forType: .png)
    pill.paste(from: board)
    await settle()
    guard session.pasted.count == 1, session.pasted[0].picture.width == 1568, pill.hasTypingFocus,
      let jpeg = session.pasted[0].jpeg, let seen = NSBitmapImageRep(data: jpeg)?.colorAt(x: 5, y: 5), seen.brightnessComponent > 0.95
    else {
      print("The picture wasn't pasted")
      return false
    }
    // Words still paste as words, beside the picture.
    board.clearContents()
    board.setString("What is this?", forType: .string)
    pill.paste(from: board)
    await settle()
    guard session.pasted.count == 1, session.prompt == "What is this?" else {
      print("Pasted words gave \(session.prompt)")
      return false
    }
    for _ in 0..<5 {
      board.clearContents()
      board.setData(picture(40), forType: .png)
      pill.paste(from: board)
    }
    await settle()
    guard session.pasted.count == PastedImage.most, panel.frame.width == PillLayout.wide else { return false }
    hide()
    guard session.pasted.isEmpty, session.about.isEmpty, session.unsent.isEmpty else {
      print("Pictures outlived the bar")
      return false
    }
    return true
  }

  /// Which keys reach the part that learns from typing.
  private func checkKeys() async -> Bool {
    func settle() async { try? await Task.sleep(for: .milliseconds(60)) }
    let saved = (hotkeys.onKey, hotkeys.learnsKeys)
    defer { (hotkeys.onKey, hotkeys.learnsKeys) = saved }
    var heard = [String]()
    var learns = false
    hotkeys.onKey = { heard.append($0.characters ?? "") }
    hotkeys.learnsKeys = { learns }
    func send(_ type: CGEventType, _ code: Int, _ flags: CGEventFlags = [], from app: Int64 = 0, again: Int64 = 0) {
      guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: type != .keyUp) else { return }
      event.type = type
      event.flags = flags
      event.setIntegerValueField(.eventSourceUnixProcessID, value: app)
      event.setIntegerValueField(.keyboardEventAutorepeat, value: again)
      _ = hotkeys.handleGlobal(type, event)
    }
    // Off means off. On, only real presses count: no releases, repeats or text from another app.
    send(.keyDown, kVK_ANSI_K)
    await settle()
    guard heard.isEmpty else { return false }
    learns = true
    send(.keyDown, kVK_ANSI_K)
    send(.keyUp, kVK_ANSI_K)
    send(.keyDown, kVK_ANSI_K, again: 1)
    send(.keyDown, kVK_ANSI_K, from: 4321)
    await settle()
    guard heard.count == 1 else {
      print("Typed keys gave \(heard.count)")
      return false
    }
    // A terminal that asks for a password has no protected box around it.
    let asks = ["Password:", "[sudo] password for reader: ", "Enter passphrase for key '/x/id':", "Verification code:", "Token: "]
    let fine = ["reader@mac ~ % git status", "Password changed.", "code/project %", "Continue? [y/n]:", ""]
    return asks.allSatisfy(Desktop.asksPassword) && !fine.contains(where: Desktop.asksPassword)
  }

  /// A call's microphone, with the echo cancellation. Nothing is kept, understood or played.
  func checkCall() async -> Bool {
    let lock = NSLock()
    nonisolated(unsafe) var pieces = 0, samples = 0, peak: Float = 0, trouble = "", first: Double?
    let start = ProcessInfo.processInfo.systemUptime
    let sound = CallSound(prefersMac: session.macMic, loudness: session.loudness) { part in
      lock.withLock {
        if first == nil { first = ProcessInfo.processInfo.systemUptime - start }
        (pieces, samples) = (pieces + 1, samples + part.count)
        peak = max(peak, part.map(abs).max() ?? 0)
      }
    } onTrouble: { text in lock.withLock { trouble = text } }
    sound.start()
    try? await Task.sleep(for: .seconds(5))
    sound.stop()
    try? await Task.sleep(for: .milliseconds(500))
    let after = lock.withLock { pieces }
    try? await Task.sleep(for: .milliseconds(500))
    print("Headphones: \(Microphone.hasHeadphones), own microphone: \(Microphone.macMic != nil)")
    return lock.withLock {
      let ended = pieces == after
      print(
        String(format: "Call: first sound after %.0f ms, %.1f s of sound, peak %.4f, ", (first ?? 0) * 1000, Double(samples) / Sound.microphoneRate, peak)
          + (ended ? "silent once stopped" : "STILL ON") + (trouble.isEmpty ? "" : ". " + trouble))
      return ended && trouble.isEmpty && Double(samples) / Sound.microphoneRate > 2.5 && peak > 0
    }
  }

  /// How long the real microphone takes from the key to the first sound. Nothing is kept or understood.
  func checkMicrophone() async -> Bool {
    let microphone = Microphone()
    var ok = true
    for round in 1...5 {
      let start = ProcessInfo.processInfo.systemUptime
      func ms() -> Double { (ProcessInfo.processInfo.systemUptime - start) * 1000 }
      guard let stream = try? microphone.start() else { print("Allow Microphone for Swoop."); return false }
      let returned = ms()
      let guardian = Task {
        try? await Task.sleep(for: .seconds(3))
        if !Task.isCancelled { microphone.stop() }
      }
      var first: Double?
      for await _ in stream {
        first = ms()
        break
      }
      guardian.cancel()
      microphone.stop()
      print(String(format: "Round %d: the key waited %.0f ms, first piece of sound after ", round, returned) + (first.map { String(format: "%.0f ms", $0) } ?? "nothing"))
      ok = ok && returned < 50 && (first ?? 9999) < 600
      try? await Task.sleep(for: .milliseconds(300))
    }
    return ok
  }

  /// Control through the real key handler, with the app's own clock and without the mic.
  private func checkControl() async -> Bool {
    func settle(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }
    let (act, pressed) = (hotkeys.onControl, hotkeys.isPressed)
    var isHeld = true
    hotkeys.isPressed = { isHeld }
    defer {
      (hotkeys.onControl, hotkeys.isPressed) = (act, pressed)
      hotkeys.forgetControl()
      hide()
    }
    var actions = [TalkKeys.Action]()
    var passed = true
    hotkeys.onControl = { [weak self] action in
      actions.append(action)
      self?.act(action)
    }
    func send(_ type: CGEventType, _ code: Int, _ flags: CGEventFlags = [], from app: Int64 = 0) -> Bool {
      guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: type != .keyUp) else { return false }
      event.type = type
      event.flags = flags
      event.setIntegerValueField(.eventSourceUnixProcessID, value: app)
      return hotkeys.handleGlobal(type, event)
    }
    // The app in front always gets its Control key.
    func control(_ down: Bool, _ more: CGEventFlags = []) {
      if send(.flagsChanged, kVK_Control, down ? more.union(.maskControl) : more) { passed = false }
    }
    func option(_ down: Bool, _ more: CGEventFlags = .maskControl) {
      if send(.flagsChanged, kVK_Option, down ? more.union(.maskAlternate) : more) { passed = false }
    }
    func twice() async {
      for _ in 0..<2 {
        control(true)
        await settle(50)
        control(false)
        await settle(80)
      }
      await settle()
    }
    func fails(_ step: String) -> Bool {
      print("Control: \(step). \(actions) · \(place) · “\(pill.typed)” · \(pill.accessibilityLabel() ?? "")")
      return false
    }
    hide()
    // Fn and its emoji key belong to other apps now.
    guard !send(.flagsChanged, kVK_Function, .maskSecondaryFn), !send(.flagsChanged, kVK_Function), !send(.keyDown, 179), actions.isEmpty else { return fails("Fn was taken") }
    // Holding it or pressing it with something else does nothing while Swoop is away.
    for _ in 0..<2 {
      control(true)
      _ = send(.keyDown, kVK_ANSI_C, .maskControl)
      control(false)
      control(true, .maskSecondaryFn)
      control(false)
    }
    await settle(500)
    guard actions.isEmpty, !panel.isVisible else { return fails("A shortcut counted") }
    await twice()
    guard actions == [.type], place == .typing, pill.hasTypingFocus else { return fails("Two taps didn’t open it") }
    await settle(450)
    // Control alone never talks. With Option it does at once, with words in the box.
    pill.write("Ask Maya about the keys")
    actions = []
    control(true)
    await settle(700)
    guard actions.isEmpty else { return fails("Control alone did something") }
    option(true)
    await settle()
    guard actions == [.talk], !pill.hasTypingFocus, !panel.isKeyWindow else { return fails("Holding didn’t talk") }
    session.recording = true
    // Swoop's own keys and other apps' don't end it.
    _ = send(.keyDown, kVK_ANSI_L, .maskCommand, from: Int64(ProcessInfo.processInfo.processIdentifier))
    _ = send(.flagsChanged, kVK_Command, [], from: Int64(ProcessInfo.processInfo.processIdentifier))
    await settle(900)
    _ = send(.keyDown, kVK_ANSI_L, [.maskControl, .maskAlternate])
    await settle()
    guard place == .talking, actions == [.talk] else { return fails("A key ended it") }
    // Letting go: the mic goes off, and the box takes typing again, with what was in it.
    option(false, .maskControl)
    control(false)
    await settle(900)
    guard actions == [.talk, .rest], !session.recording, place == .typing else { return fails("Letting go") }
    session.settling = false
    session.status = "Ready on this Mac"
    pill.sync()
    await settle(400)
    guard pill.hasTypingFocus, panel.isKeyWindow, pill.typed == "Ask Maya about the keys" else { return fails("The box didn’t come back") }
    // Escape while talking.
    pill.write("")
    self.act(.talk)
    session.recording = true
    session.heard = "Open my"
    guard send(.keyDown, kVK_Escape), send(.keyUp, kVK_Escape) else { return fails("Escape was passed on") }
    await settle()
    guard place == .typing, !session.recording, pill.typed == "Open my" else { return fails("Escape") }
    // The key comes up at a password prompt, where nobody sees it. The mic still goes off.
    actions = []
    control(true)
    option(true)
    await settle(500)
    guard actions == [.talk] else { return fails("Holding again") }
    session.recording = true
    isHeld = false
    await settle(1500)
    guard actions == [.talk, .rest], !session.recording else { return fails("A lost key") }
    isHeld = true
    session.settling = false
    pill.write("")
    // While it works, two taps bring the box to type in. In the box they leave, and the work goes on.
    session.busy = true
    yieldKeyboard()
    await settle(450)
    actions = []
    await twice()
    guard actions == [.type], panel.isVisible, pill.hasTypingFocus, session.busy else { return fails("Two taps while it works") }
    await settle(450)
    await twice()
    guard actions == [.type, .leave], !panel.isVisible, session.busy else { return fails("Two taps in the box while it works") }
    await settle(450)
    await twice()
    guard actions == [.type, .leave, .type], panel.isVisible, pill.hasTypingFocus, session.busy else { return fails("Two taps once it was away") }
    session.busy = false
    pill.sync()
    // Two taps leave.
    actions = []
    await settle(450)
    await twice()
    guard actions == [.leave], !panel.isVisible, place == .away, !session.busy else { return fails("Two taps didn’t close it") }
    // From another app: the box comes up without the keyboard. A shortcut with both keys puts it away again.
    actions = []
    await settle(450)
    control(true); option(true)
    await settle()
    guard actions == [.talk], panel.isVisible, !panel.isKeyWindow else { return fails("Talking from another app") }
    session.recording = true
    if send(.keyDown, kVK_LeftArrow, [.maskControl, .maskAlternate]) { passed = false }
    await settle()
    guard actions == [.talk, .drop], !panel.isVisible, !session.recording else { return fails("A shortcut with both keys") }
    option(false); control(false)
    await settle(450)
    actions = []
    // Both twice: a call, or hanging up. The box stays between the two, and goes after only one.
    func both() async {
      control(true); option(true)
      await settle(90)
      session.recording = actions.last == .talk
      option(false, .maskControl); control(false)
      await settle(90)
    }
    await both()
    guard actions == [.talk, .slip], panel.isVisible, !session.recording else { return fails("One tap of both") }
    await both()
    guard actions == [.talk, .slip, .talk, .call], panel.isVisible, !panel.isKeyWindow else { return fails("Two taps of both") }
    hide()
    await settle(700)
    actions = []
    await both()
    await settle(900)
    guard actions == [.talk, .slip], !panel.isVisible, place == .away else { return fails("One tap of both left the box") }
    actions = []
    // In the middle of a request, only the box leaves, and it is back with the result.
    show()
    let id = session.begin("Opening Notes…")
    await settle(450)
    await twice()
    guard !panel.isVisible, session.busy, session.run == id, tucked else { return fails("Leaving ended the request") }
    session.result = "Opened Notes."
    session.end("Opened Notes.")
    await settle(300)
    guard panel.isVisible, !panel.isKeyWindow, !tucked, session.message == "Opened Notes." else { return fails("The result didn’t show") }
    return passed
  }

  /// The bar takes typing in the middle of an action, grows with it and stays put.
  private func checkTyping() async -> Bool {
    func settle() async { try? await Task.sleep(for: .milliseconds(60)) }
    defer { hide() }
    show()
    await settle()
    let start = panel.frame
    session.busy = true
    pill.sync()
    guard pill.hasTypingFocus, pill.composing else {
      print("No typing while busy")
      return false
    }
    pill.write("Also ask them how long the delivery will take, and tell them that mornings are the best for me")
    await settle()
    guard panel.frame.width == PillLayout.wide, panel.frame.height > 50,
      abs(panel.frame.midX - start.midX) < 1, abs(panel.frame.minY - start.minY) < 1, pill.composing, session.busy
    else {
      print("The bar didn’t grow · \(panel.frame) from \(start)")
      return false
    }
    pill.write("")
    await settle()
    // “Stop” in the bar ends whatever is running and leaves the bar open.
    session.enter("Stop.")
    await settle()
    return !session.busy && panel.isVisible && session.steering.isEmpty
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
          event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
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
    // Stopping an action keeps the mic. One Escape goes to typing, the next closes Swoop.
    session.busy = true
    session.cancelAction("Stopped. Still listening.")
    guard session.recording, !session.busy, panel.isVisible else {
      print("Stopping an action stopped the mic")
      return false
    }
    guard escape() else {
      print("Escape was ignored")
      return false
    }
    await settle()
    guard panel.isVisible, !session.recording, pill.hasTypingFocus, escape() else {
      print("Escape didn’t go to typing")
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

  /// Asking for a page of Swoop's window opens it there, and its switches follow the real settings.
  private func checkHub() async -> Bool {
    defer {
      hub?.window.orderOut(nil)
      hide()
    }
    show()
    for (said, page) in [("Open your settings", Hub.settings), ("Show me my dictation history", .history), ("Open Swoop", .home)] {
      session.enter(said)
      for _ in 0..<60 where session.busy || hub?.model.page != page { try? await Task.sleep(for: .milliseconds(50)) }
      guard let hub, hub.window.isVisible, hub.model.page == page, !session.failed else {
        print("“\(said)” → \(hub?.model.page?.rawValue ?? "no window") · \(session.status) · \(session.result)")
        return false
      }
    }
    guard let model = hub?.model else { return false }
    // They were off while the request ran, and come back by themselves.
    try? await Task.sleep(for: .milliseconds(400))
    guard !session.busy, model.groups.flatMap(\.switches).contains(where: \.can) else {
      print("The switches stayed off")
      return false
    }
    for item in model.groups.flatMap(\.switches) where item.isOn != item.setting.isOn() || item.can != item.setting.can() {
      print("The switch “\(item.setting.title)” is wrong")
      return false
    }
    // A switch that isn't allowed to turn on goes back.
    var on = false, tries = 0
    let stubborn = HubSwitch(Setting(id: "x", group: .mac, title: "x", note: "", isOn: { on }) {
      tries += 1
      on = tries > 1
    })
    stubborn.onChange = { stubborn.refresh() }
    stubborn.isOn = true
    guard tries == 1, !stubborn.isOn else { return false }
    stubborn.isOn = true
    guard tries == 2, stubborn.isOn else { return false }
    // The history survives a restart, is private to this user, and leaves out what looks secret.
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("swoop-journal-check.json")
    defer { try? FileManager.default.removeItem(at: file) }
    try? FileManager.default.removeItem(at: file)
    let suite = "local.swoop.assistant.test.one"
    guard let prefs = UserDefaults(suiteName: suite) else { return false }
    prefs.removePersistentDomain(forName: suite)
    defer { prefs.removePersistentDomain(forName: suite) }
    let records = Records(file, preferences: prefs)
    records.add(.dictation, "The door is blue.\n\nThe floor is red.", app: "Notes", seconds: 3)
    records.add(.dictation, "The door is green", app: "Notes", hidden: true)
    records.add(.dictation, "my password is hunter2", app: "Notes")
    records.keepsText = false
    records.add(.request, "open the notes", app: "Notes")
    records.finish()
    let again = Records(file, preferences: prefs)
    let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int
    guard again.journal.entries.map(\.text) == ["The door is blue.\n\nThe floor is red.", nil, nil, nil],
      again.stats.dictations == 3, again.stats.requests == 1, mode == 0o600
    else {
      print("History · \(again.journal.entries.map(\.text)) mode=\(mode ?? 0)")
      return false
    }
    return true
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
    // The built-in rules have to do this by themselves.
    let plans = Engine.plans
    Engine.use { $0 = .init(claude: false, chatGPT: false, local: false) }
    defer { Engine.use { $0 = plans } }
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
    await say("remember that I use Blender for 3D")
    guard sample.notebook.lessons.notes == ["I use Blender for 3D"] else { return lost(5) }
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
      sample.result == "Mock launch", sample.records.journal.entries.last?.reply?.text == "Mock launch"
    else {
      print("launch: hits=\(hits) busy=\(sample.busy) failed=\(sample.failed) · " + sample.status + " · " + sample.result)
      return false
    }
    sample.autoApprove = false
    sample.prompt = "Open Google Chrome"
    sample.submit()
    await sample.job?.value
    let asked = sample.records.journal.entries.last?.reply?.text
    guard hits == 1, sample.proposal?.action == .open("com.google.Chrome"), !sample.busy, asked?.hasPrefix("I asked you first") == true else {
      print("review: hits=\(hits) busy=\(sample.busy) · " + sample.status + " · " + sample.result)
      return false
    }
    sample.stop()
    guard sample.records.journal.entries.last?.reply?.text == "You stopped it." else { return false }
    sample.autoApprove = true
    sample.prompt = "Open Passwords"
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
