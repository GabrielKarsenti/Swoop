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
    // Put somewhere else, it opens there next time, for typing and for dictation.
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
    pill.forcedWords = false
    session.flow = FlowState()
    showFlow(true)
    await settle()
    guard panel.frame.size == PillLayout.wave, hypot(panel.frame.midX - middle.x, panel.frame.midY - middle.y) < 2 else {
      print("The wave is at \(panel.frame), not around \(middle)")
      return false
    }
    // The wave can be moved too.
    pull(CGSize(width: area.maxX - 300 - panel.frame.minX, height: area.midY + 60 - panel.frame.minY))
    let wave = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
    try? await Task.sleep(for: .milliseconds(260))
    session.flow = nil
    showFlow(false)
    pill.forcedWords = nil
    guard press(kVK_ANSI_S, flags: right) else { return false }
    await settle()
    guard panel.frame.size == PillLayout.size, hypot(panel.frame.midX - wave.x, panel.frame.midY - wave.y) < 2 else {
      print("The box is at \(panel.frame), not where the wave was, \(wave)")
      return false
    }
    resetSpot()
    guard abs(panel.frame.minX - initial.x) < 1, abs(panel.frame.minY - initial.y) < 1 else { return false }
    voice = 0
    print("oneBox=pass rememberedPlace=pass")
    guard await checkDragging() else {
      print("Dragging failed")
      return false
    }
    print("dragAnywhere=pass clicksStayClicks=pass answerComesAlong=pass")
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
    guard await checkNotices() else {
      print("Notices failed")
      return false
    }
    print("noticesLeave=pass answersStay=pass closeButton=pass ownSettings=pass")
    guard await checkFn() else {
      print("Fn dictation failed")
      return false
    }
    print("fnHold=pass fnTwice=pass fnShortcuts=pass typeAndTalk=pass bottomBar=pass")
    guard await checkKeys() else {
      print("Keystroke learning failed")
      return false
    }
    print("fnControl=pass typedKeys=pass passwordPrompts=pass")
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
    // The close button sits in the top left corner. It takes the box along, unless that is in use.
    let button = answerBox.closeButton
    guard button.frame.maxX < 34, button.frame.midY > answerBox.surface.bounds.height - 30, !button.isHidden else { return false }
    button.performClick(nil)
    await settle()
    guard !answerBox.panel.isVisible, !panel.isVisible, session.result.isEmpty else {
      print("The answer didn’t close")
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
    explainFlow()
    session.announce("Done with the oven.")
    await settle(500)
    guard panel.isVisible, session.result == "Done with the oven." else { return false }
    // Every name Claude may use belongs to a real switch, and asking flips it.
    let ids = Set(settings.map(\.id))
    guard ids == Set(OwnSetting.allCases.map(\.rawValue)) else {
      print("Switches without a name: \(ids.symmetricDifference(OwnSetting.allCases.map(\.rawValue)))")
      return false
    }
    let words = session.showsWords
    defer { session.showsWords = words }
    hide()
    show()
    session.enter("turn \(words ? "off" : "on") show my words while I dictate")
    for _ in 0..<40 where session.showsWords == words { await settle(50) }
    guard session.showsWords != words, session.result.contains("Show my words") else {
      print("Asking didn’t change the switch · \(session.status) · \(session.result)")
      return false
    }
    return change(.words, to: !words).contains("already")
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

  /// Fn with Control, and which keys reach the part that learns from typing.
  private func checkKeys() async -> Bool {
    func settle() async { try? await Task.sleep(for: .milliseconds(60)) }
    let saved = (hotkeys.onFlow, hotkeys.usesFn, hotkeys.onKey, hotkeys.learnsKeys)
    defer { (hotkeys.onFlow, hotkeys.usesFn, hotkeys.onKey, hotkeys.learnsKeys) = saved }
    var actions = [TalkKeys.Action]()
    var heard = [String]()
    var learns = false
    hotkeys.onFlow = { actions.append($0) }
    hotkeys.usesFn = { true }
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
    send(.flagsChanged, kVK_Function, [.maskSecondaryFn, .maskControl])
    try? await Task.sleep(for: .milliseconds(450))
    send(.flagsChanged, kVK_Function)
    await settle()
    guard actions.contains(.command), actions.last == .finish else {
      print("Fn with Control gave \(actions)")
      return false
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

  /// Fn through the real key handler, without the mic.
  private func checkFn() async -> Bool {
    func settle(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }
    let act = hotkeys.onFlow
    let allowed = hotkeys.usesFn
    defer {
      hotkeys.onFlow = act
      hotkeys.usesFn = allowed
      hide()
    }
    var actions = [TalkKeys.Action]()
    hotkeys.onFlow = { actions.append($0) }
    func fn(_ down: Bool, _ more: CGEventFlags = []) -> Bool {
      guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Function), keyDown: down) else { return false }
      event.type = .flagsChanged
      event.flags = down ? more.union(.maskSecondaryFn) : more
      return hotkeys.handleGlobal(.flagsChanged, event)
    }
    func key(_ code: Int, _ down: Bool = true) -> Bool {
      guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down) else { return false }
      event.flags = []
      event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
      return hotkeys.handleGlobal(down ? .keyDown : .keyUp, event)
    }
    // While another app owns the key, Swoop leaves it alone.
    hotkeys.usesFn = { false }
    guard !fn(true), !fn(false), !key(179) else {
      print("Fn step 1")
      return false
    }
    await settle()
    guard actions.isEmpty else {
      print("Fn step 2")
      return false
    }
    hotkeys.usesFn = { true }
    // Hold.
    guard fn(true) else {
      print("Fn step 3")
      return false
    }
    await settle(450)
    guard fn(false) else {
      print("Fn step 4")
      return false
    }
    await settle()
    guard actions == [.start, .finish] else {
      print("Hold gave \(actions)")
      return false
    }
    // Tap twice, other keys in between, then once more.
    actions = []
    guard fn(true), fn(false), fn(true), fn(false), !key(kVK_ANSI_A), key(179) else {
      print("Fn step 5")
      return false
    }
    await settle(600)
    guard actions == [.start, .lock], fn(true), fn(false) else {
      print("Two taps gave \(actions)")
      return false
    }
    await settle()
    guard actions == [.start, .lock, .finish] else {
      print("The last tap gave \(actions)")
      return false
    }
    // A third quick tap throws it away, and Space while Fn is held goes on without the key.
    actions = []
    guard fn(true), fn(false), fn(true), fn(false), fn(true), fn(false) else { return false }
    await settle()
    guard actions == [.start, .lock, .cancel] else {
      print("Three quick taps gave \(actions)")
      return false
    }
    actions = []
    guard fn(true), key(kVK_Space), key(kVK_Space), key(kVK_Space, false), fn(false) else {
      print("Fn with Space was typed")
      return false
    }
    await settle(600)
    guard actions == [.start, .lock], fn(true), key(kVK_Space), key(kVK_Space, false), fn(false) else {
      print("Fn with Space gave \(actions)")
      return false
    }
    await settle()
    guard actions == [.start, .lock, .finish], !key(kVK_Space), !key(kVK_Space, false) else {
      print("Fn with Space didn’t end it: \(actions)")
      return false
    }
    // One tap does nothing. The clock runs in the app here, not in the test.
    actions = []
    guard fn(true), fn(false) else {
      print("Fn step 6")
      return false
    }
    await settle(650)
    guard actions == [.start, .cancel] else {
      print("One tap gave \(actions)")
      return false
    }
    // Control after two taps opens Swoop: once to type, twice to talk.
    func control() {
      for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Control), keyDown: down) else { return }
        event.type = .flagsChanged
        event.flags = down ? .maskControl : []
        _ = hotkeys.handleGlobal(.flagsChanged, event)
      }
    }
    actions = []
    guard fn(true), fn(false), fn(true), fn(false) else {
      print("Fn step 7")
      return false
    }
    control()
    await settle(520)
    guard actions == [.start, .lock, .type] else {
      print("One Control gave \(actions)")
      return false
    }
    actions = []
    guard fn(true), fn(false), fn(true), fn(false) else {
      print("Fn step 8")
      return false
    }
    control()
    control()
    await settle(520)
    guard actions == [.start, .lock, .talk] else {
      print("Two Controls gave \(actions)")
      return false
    }
    // Words already said aren’t lost on the way to typing, and a typed draft isn’t on the way back.
    session.flow = FlowState()
    showFlow(true)
    session.flow?.words = "Ask Maya about the keys"
    self.act(.type)
    await settle()
    guard session.flow == nil, place == .typing, pill.hasTypingFocus, pill.typed == "Ask Maya about the keys" else {
      print("Typing began with “\(pill.typed)” as \(place)")
      return false
    }
    self.act(.talk)
    await settle()
    session.recording = true
    guard place == .talking, !pill.hasTypingFocus, !panel.isKeyWindow else {
      print("Fn step 9")
      return false
    }
    actions = []
    guard key(kVK_Escape), key(kVK_Escape, false) else {
      print("Fn step 10")
      return false
    }
    await settle()
    guard actions == [.type] else {
      print("Escape while talking gave \(actions)")
      return false
    }
    self.act(.type)
    await settle()
    guard place == .typing, !session.recording, pill.typed == "Ask Maya about the keys" else {
      print("Back to typing with “\(pill.typed)” as \(place)")
      return false
    }
    // Fn leaves. Held, it goes on as a dictation.
    actions = []
    guard fn(true), fn(false) else {
      print("Fn step 11")
      return false
    }
    await settle()
    guard actions == [.start, .leave] else {
      print("Fn in Swoop gave \(actions)")
      return false
    }
    await settle(450)
    session.flow = FlowState()
    self.act(.alone)
    await settle()
    guard session.flow != nil, panel.isVisible, place == .away, !panel.isKeyWindow, session.prompt.isEmpty else {
      print("Holding Fn in Swoop left \(place)")
      return false
    }
    session.flow = nil
    showFlow(false)
    guard !panel.isVisible else {
      print("Fn step 12")
      return false
    }
    // Fn with another key or modifier is a shortcut. Escape throws the dictation away.
    actions = []
    guard fn(true), !key(kVK_ForwardDelete), fn(false), !fn(true, .maskCommand), !fn(false) else {
      print("Fn step 13")
      return false
    }
    guard fn(true), fn(false), fn(true), fn(false), key(kVK_Escape), key(kVK_Escape, false), !key(kVK_Escape) else {
      print("Fn step 14")
      return false
    }
    _ = key(kVK_Escape, false)
    await settle()
    guard actions == [.start, .cancel, .start, .lock, .cancel] else {
      print("Shortcuts gave \(actions)")
      return false
    }
    // Without the words there is only a small wave, and only the countdown brings the bar.
    hide()
    panel.alphaValue = 0
    pill.forcedWords = false
    defer { pill.forcedWords = nil }
    session.flow = FlowState()
    showFlow(true)
    await settle()
    let area = panel.screen?.visibleFrame ?? .zero
    let secret = "I sent the report and I will bring the red folder tomorrow because the blue one is empty."
    session.flow?.words = secret
    await settle()
    guard panel.isVisible, !panel.canBecomeKey, panel.frame.size == PillLayout.wave, abs(panel.frame.midX - area.midX) < 2,
      panel.frame.minY < area.minY + 40, !pill.wave.isHidden, pill.wave.frame == pill.bounds, pill.microphone.isHidden, pill.closeButton.isHidden,
      pill.accessibilityLabel()?.contains("red folder") == false
    else {
      print("Wave at \(panel.frame) in \(area) says \(pill.accessibilityLabel() ?? "nothing")")
      return false
    }
    session.flow?.sending = 3
    await settle()
    guard panel.frame.height >= 36, abs(panel.frame.midX - area.midX) < 80, pill.wave.isHidden, !pill.closeButton.isHidden,
      pill.accessibilityLabel()?.contains("Esc to stop") == true
    else {
      print("Countdown at \(panel.frame) says \(pill.accessibilityLabel() ?? "nothing")")
      return false
    }
    session.flow = nil
    showFlow(false)
    await settle()
    guard !panel.isVisible, pill.wave.isHidden else {
      print("Fn step 15")
      return false
    }
    // With the words, the bar comes up at the bottom without taking the keyboard, and leaves again.
    pill.forcedWords = true
    session.flow = FlowState()
    showFlow(true)
    await settle()
    guard panel.isVisible, !panel.isKeyWindow, abs(panel.frame.midX - area.midX) < 2, panel.frame.minY < area.minY + 40,
      pill.accessibilityLabel()?.contains("let go to finish") == true, pill.microphone.activity == .recording
    else {
      print("Bar at \(panel.frame) in \(area) says \(pill.accessibilityLabel() ?? "nothing")")
      return false
    }
    session.flow?.words = secret
    await settle()
    let grew = panel.frame.width == PillLayout.wide && panel.frame.height > 36 && area.contains(panel.frame)
    session.flow = nil
    showFlow(false)
    await settle()
    return grew && !panel.isVisible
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
