import AppKit
import Combine
import Policy

final class SwoopPanel: NSPanel {
  /// Where ⌘V goes, from the bar and from the answer under it.
  weak var bar: PillView?
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
      event.charactersIgnoringModifiers == "v", let bar
    {
      bar.paste()
      return true
    }
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
      let editor = firstResponder as? NSTextView
    {
      switch event.charactersIgnoringModifiers {
      case "v": editor.pasteAsPlainText(nil)
      case "c": editor.copy(nil)
      case "x": editor.cut(nil)
      case "a": editor.selectAll(nil)
      case "z": editor.undoManager?.undo()
      default: return super.performKeyEquivalent(with: event)
      }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  var item: NSStatusItem!
  var panel: SwoopPanel!
  #if LAB
    let session = Session(preferences: Lab.preferences(), runStep: Lab.run)
  #else
    let session = Session()
  #endif
  let hotkeys = Shortcuts()
  let reviewPanel = NSPopover()
  private var observation: AnyCancellable?
  private var pressure: DispatchSourceMemoryPressure?
  lazy var pill = PillView(session: session)
  lazy var answerBox = AnswerBox(pill: pill)
  /// The top left corner of the small pill, and where the pill was last put.
  private var home = NSPoint.zero
  private var placed = NSRect.zero
  private let checking = CommandLine.arguments.contains("--check-shortcuts")
  private var permissionRetry: Timer?
  /// Watches for the user going somewhere else while a typed request runs.
  private var elsewhere: Any?
  /// The bar is only on screen because of a dictation.
  private var flowOnly = false
  weak var trackingMenu: NSMenu?
  private var news = [(text: String, then: String?)]()
  private var courier: Timer?
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    Access.use(session.reach)
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(
      systemSymbolName: "paperplane.fill", accessibilityDescription: "Swoop")
    item.button?.toolTip = nil
    item.button?.removeAllToolTips()
    item.button?.target = self
    item.button?.action = #selector(clicked)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    panel = SwoopPanel(
      contentRect: NSRect(origin: .zero, size: PillLayout.size),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.title = "Swoop"
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.animationBehavior = .none
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.isMovable = true
    panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isReleasedWhenClosed = false
    panel.isRestorable = false
    panel.delegate = self
    panel.contentView = pill
    panel.bar = pill
    panel.initialFirstResponder = pill
    panel.setContentSize(PillLayout.size)
    pill.onVoice = { [weak self] in self?.toggleVoice() }
    pill.onMenu = { [weak self] in self?.makeMenu() ?? NSMenu() }
    pill.onReview = { [weak self] request in self?.review(request) }
    observation = session.$proposal.sink { [weak self] pending in
      if pending == nil {
        self?.reviewPanel.close()
        self?.reviewPanel.contentViewController = nil
      }
    }
    pressure = DispatchSource.makeMemoryPressureSource(
      eventMask: [.warning, .critical], queue: .main)
    pressure?.setEventHandler { [weak self] in
      guard let self else { return }
      if !self.session.busy { self.session.unloadModels() }
    }
    pressure?.resume()
    pill.onHide = { [weak self] in self?.hide() }
    pill.onSync = { [weak self] in
      self?.fit()
      self?.answerBox.update()
      self?.stayOpen()
    }
    pill.onEnter = { [weak self] in self?.follow() }
    hotkeys.onOpen = { [weak self] in self?.show() }
    hotkeys.onVoice = { [weak self] in self?.toggleVoice() }
    hotkeys.onHide = { [weak self] in self?.hide() }
    // One stray Escape in another app shouldn't end a long chat either.
    hotkeys.isListening = { [weak self] in
      self?.session.recording == true || self?.session.chatting == true
    }
    hotkeys.usesFn = { [weak self] in self?.session.usesFn == true && !Session.fnTaken }
    hotkeys.onFlow = { [weak self] action in
      guard let session = self?.session else { return }
      switch action {
      case .start: session.startFlow()
      case .command: session.commandFlow()
      case .lock: session.lockFlow()
      case .finish: session.finishFlow()
      case .cancel: session.cancelFlow()
      case .none: break
      }
    }
    hotkeys.isFlowing = { [weak self] in self?.session.flow != nil }
    hotkeys.canRepeat = { [weak self] in
      self?.session.usesFn == true && self?.session.lastFlow.isEmpty == false && self?.session.flow == nil && !Session.fnTaken
    }
    hotkeys.learnsKeys = { [weak self] in self?.session.coach.isOn == true }
    hotkeys.onKey = { [weak self] key in self?.session.coach.heard(key) }
    hotkeys.onRepeat = { [weak self] in self?.session.repeatFlow() }
    session.onFlow = { [weak self] on in self?.showFlow(on) }
    session.onRequest = { [weak self] text in self?.request(text) }
    session.onExplain = { [weak self] in self?.explainFlow() }
    session.onDictated = { [weak self] text in self?.pill.insert(text) == true }
    session.onYield = { [weak self] in self?.yieldKeyboard() }
    session.composing = { [weak self] in self?.pill.composing == true }
    session.waiting.onNews = { [weak self] text, then in
      self?.news.append((text, then))
      self?.deliver()
    }
    hotkeys.opener = opener
    hotkeys.install(for: panel)
    let notifications = NSWorkspace.shared.notificationCenter
    notifications.addObserver(
      self, selector: #selector(frontChanged), name: NSWorkspace.didActivateApplicationNotification,
      object: nil)
    notifications.addObserver(
      self, selector: #selector(sleepNow), name: NSWorkspace.willSleepNotification, object: nil)
    notifications.addObserver(
      self, selector: #selector(frontChanged), name: NSWorkspace.didWakeNotification, object: nil)
    for name in [
      NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification,
    ] {
      notifications.addObserver(self, selector: #selector(sleepNow), name: name, object: nil)
    }
    panel.orderOut(nil)
    if checking {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [self] in
        Task { @MainActor in exit(await self.checkShortcuts() ? 0 : 1) }
      }
    } else if CommandLine.arguments.contains("--check-spotlight") {
      Task { @MainActor in exit(await self.checkSpotlight() ? 0 : 1) }
    } else if CommandLine.arguments.contains("--check-browser") {
      Task { @MainActor in exit(await self.checkLive(browser: true) ? 0 : 1) }
    } else if CommandLine.arguments.contains("--check-live") {
      Task { @MainActor in exit(await self.checkLive() ? 0 : 1) }
    } else {
      #if LAB
        Task { @MainActor in await self.runLab() }
        return
      #else
        hotkeys.refreshGlobal()
        updateSetupReport()
        session.microphone.prefersMac = session.macMic
        // The first use after a start is slow, so get that out of the way.
        if session.usesFn, !Session.fnTaken { Polisher.warm() }
      #endif
    }
  }
  func windowDidResignKey(_ notification: Notification) {
    hotkeys.resetPanel()
  }
  /// The user typed a request in the bar. Unless they click or type somewhere else meanwhile, the
  /// bar is ready for the next one when it is done.
  private func follow() {
    stopFollowing()
    elsewhere = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) {
      [weak self] event in
      // Swoop's own clicks and keys carry its process ID. The person's carry none.
      guard event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0 == 0 else { return }
      MainActor.assumeIsolated { self?.stopFollowing() }
    }
  }
  func stopFollowing() {
    if let elsewhere { NSEvent.removeMonitor(elsewhere) }
    elsewhere = nil
  }
  /// Nothing is left to do, or Swoop needs an answer.
  private var free: Bool {
    guard panel.isVisible, !session.recording, session.flow == nil, session.typist == nil, !session.openBox else { return false }
    return !session.busy || session.pursuit?.question != nil && session.pursuit?.chat == nil
  }
  private func stayOpen() {
    guard elsewhere != nil, free, !pill.hasTypingFocus else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
      guard let self, self.elsewhere != nil, self.free, !self.pill.hasTypingFocus else { return }
      // A request waiting for “send it” isn't over yet.
      if !self.session.busy, self.session.proposal == nil { self.stopFollowing() }
      self.panel.makeKey()
      self.pill.beginEditing()
    }
  }
  /// Leave the pill on screen and return the keyboard to the app in front.
  func yieldKeyboard() {
    pill.endEditing()
    guard panel.isVisible, panel.isKeyWindow || answerBox.panel.isKeyWindow else { return }
    answerBox.close()
    panel.orderOut(nil)
    panel.orderFrontRegardless()
    pill.sync()
  }
  // The box moves with the pill. Once a drag ends, keep it on screen.
  func windowDidMove(_ notification: Notification) {
    NSObject.cancelPreviousPerformRequests(
      withTarget: self, selector: #selector(settleAnswer), object: nil)
    perform(#selector(settleAnswer), with: nil, afterDelay: 0.15)
  }
  @objc private func settleAnswer() { answerBox.place() }
  /// Make the pill as big as its words need.
  func fit() {
    guard panel.isVisible else { return }
    let now = panel.frame
    // The user dragged it, so it grows from there.
    if now.origin != placed.origin || now.size != placed.size { home = NSPoint(x: now.minX, y: now.maxY) }
    let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? now
    let next = PillLayout.frame(pill.wanted, home: home, in: screen)
    placed = next
    guard next != now else { return }
    panel.setFrame(next, display: true)
    panel.invalidateShadow()
    answerBox.place()
  }
  @objc func frontChanged() {
    if !checking {
      let previous = hotkeys.available
      hotkeys.refreshGlobal()
      if previous != hotkeys.available { updateSetupReport(force: true) }
    }
    if panel.isVisible { session.refresh() }
  }
  @objc func sleepNow() {
    hotkeys.resetGlobal()
    hide()
    session.unloadModels()
  }
  @objc func clicked() {
    let event = NSApp.currentEvent
    if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
      if let button = item.button {
        makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
      }
    } else if panel.isVisible {
      hide()
    } else {
      show()
    }
  }
  /// While Fn dictation runs, the bar sits at the bottom of the screen and leaves the keyboard
  /// alone. If it was open already, it stays where it is.
  func showFlow(_ on: Bool) {
    if on, !panel.isVisible {
      flowOnly = true
      let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
      let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
      pill.sync()
      placed = NSRect(
        origin: NSPoint(x: area.midX - PillLayout.size.width / 2, y: area.minY + 28), size: PillLayout.size)
      home = NSPoint(x: placed.minX, y: placed.maxY)
      panel.setFrame(placed, display: false)
      panel.orderFrontRegardless()
      fit()
    } else if !on {
      hotkeys.endFn()
      pill.sync()
      guard flowOnly else { return }
      flowOnly = false
      panel.orderOut(nil)
    }
  }
  /// There is something to read, so the bar stays and works as usual.
  func explainFlow() {
    hotkeys.endFn()
    if !panel.isVisible {
      showFlow(true)
      flowOnly = false
    }
    flowOnly = false
    session.isOpen = true
    pill.endEditing()
    pill.sync()
  }
  /// Fn with Control asked for something. The bar stays to show what happens, and the keyboard
  /// stays with the app in front.
  func request(_ text: String) {
    explainFlow()
    session.failed = false
    session.refresh()
    session.prepareModels()
    if Rules.isStop(text) {
      session.take([.stop])
    } else if let yes = Ear.confirms(text) {
      session.take([.yes(yes)])
    } else {
      session.take([.command(text, done: [])])
    }
  }
  /// A timer went off, or a window Swoop was watching changed. It waits its turn, and it never takes
  /// the keyboard from what the user is doing.
  func deliver() {
    courier?.invalidate()
    courier = nil
    guard let (text, then) = news.first else { return }
    guard !session.busy, session.proposal == nil, session.flow == nil, session.typist == nil, session.pumping == nil, !pill.composing, !Self.locked
    else {
      courier = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated { self?.deliver() }
      }
      return
    }
    news.removeFirst()
    explainFlow()
    if !text.isEmpty {
      NSSound(named: "Glass")?.play()
      session.announce(text)
      pill.sync()
    }
    if let then { request(then) }
    if !news.isEmpty { deliver() }
  }
  private static var locked: Bool {
    let now = CGSessionCopyCurrentDictionary() as? [String: Any]
    return now?["CGSSessionScreenIsLocked"] as? Bool == true
  }
  var opener: ShortcutFilter.Opener {
    get { session.preferences.string(forKey: "opener").flatMap(ShortcutFilter.Opener.init) ?? .rightCommand }
    set {
      session.preferences.set(newValue.rawValue, forKey: "opener")
      hotkeys.opener = newValue
    }
  }
  func toggleVoice() {
    guard panel.isVisible else { return }
    if session.flow != nil {
      hotkeys.endFn()
      session.finishFlow()
      return
    }
    if session.recording {
      session.release()
    } else {
      // The mic can come on in the middle of something, to change it or stop it by voice.
      pill.endEditing()
      session.listen()
    }
    pill.sync()
  }
  func hide() {
    trackingMenu?.cancelTracking()
    trackingMenu = nil
    hotkeys.resetPanel()
    reviewPanel.close()
    reviewPanel.contentViewController = nil
    stopFollowing()
    pill.endEditing(keeping: false)
    session.clear()
    session.target = nil
    pill.sync()
    answerBox.close()
    panel.orderOut(nil)
  }
  func openingOrigin() -> NSPoint {
    if let button = item.button, let window = button.window, let screen = window.screen {
      let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
      if icon.intersects(screen.frame) && icon.maxY > screen.frame.midY {
        return PillLayout.origin(below: icon, in: screen.visibleFrame)
      }
    }
    let screen =
      NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
    let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    return PillLayout.origin(
      below: NSRect(x: frame.maxX - 160, y: frame.maxY, width: 24, height: 24), in: frame)
  }
  func show() {
    trackingMenu?.cancelTracking()
    trackingMenu = nil
    session.refresh()
    flowOnly = false
    if !panel.isVisible {
      pill.sync()
      placed = NSRect(origin: openingOrigin(), size: PillLayout.size)
      home = NSPoint(x: placed.minX, y: placed.maxY)
      panel.setFrame(placed, display: false)
    }
    panel.makeKeyAndOrderFront(nil)
    session.isOpen = true
    if !checking { session.prepareModels() }
    pill.beginEditing()
    fit()
  }
  func refreshPermissions(retry: Bool = false) {
    session.refreshPermissions()
    if !checking {
      hotkeys.refreshGlobal(retry: retry)
      updateSetupReport(force: true)
    }
  }
  func requestShortcut() {
    session.requestAccess()
    permissionRetry?.invalidate()
    var remaining = 60
    permissionRetry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) {
      [weak self] timer in
      MainActor.assumeIsolated {
        guard let self else {
          timer.invalidate()
          return
        }
        remaining -= 1
        if AXIsProcessTrusted() || remaining <= 0 {
          self.refreshPermissions()
          timer.invalidate()
        }
      }
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  { false }
  func applicationWillTerminate(_ notification: Notification) { session.stop() }
}

signal(SIGPIPE, SIG_IGN)
MainActor.assumeIsolated {
  let app = NSApplication.shared
  if CommandLine.arguments.contains("--render-test") {
    do {
      try Diagnostics.preview(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
      exit(0)
    } catch {
      print(error.localizedDescription)
      exit(1)
    }
  }
  if CommandLine.arguments.contains("--check") || CommandLine.arguments.contains("--check-speech") {
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
      let voice = Worker(.voice)
      let model = Worker(.model)
      var code: Int32 = 0
      do {
        try await Diagnostics.run(
          model: model, voice: voice, includeModel: CommandLine.arguments.contains("--check")
        ) {
          print($0)
          fflush(stdout)
        }
        print("PASS")
      } catch {
        print(error.localizedDescription)
        code = 1
      }
      voice.cancel()
      model.cancel()
      exit(code)
    }
    app.run()
    return
  }
  if let flag = CommandLine.arguments.firstIndex(of: "--dictate") {
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
      do {
        try await Diagnostics.dictate(Array(CommandLine.arguments[(flag + 1)...]))
        exit(0)
      } catch {
        print(error.localizedDescription)
        exit(1)
      }
    }
    app.run()
    return
  }
  if let flag = CommandLine.arguments.firstIndex(of: "--learn-screens") {
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in exit(await PortraitRun.start(Array(CommandLine.arguments[(flag + 1)...]))) }
    app.run()
    return
  }
  let delegate = AppDelegate()
  app.delegate = delegate
  withExtendedLifetime(delegate) { app.run() }
}
