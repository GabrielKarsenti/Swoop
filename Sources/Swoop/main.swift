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
  // A click on the wave leaves the keyboard with the app the words are for.
  override var canBecomeKey: Bool { bar?.waving != true }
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
  private(set) var home = NSPoint.zero
  private var placed = NSRect.zero
  /// Words typed in the box before the mic came on.
  private var unsent = ""
  private let checking = CommandLine.arguments.contains("--check-shortcuts")
  private var permissionRetry: Timer?
  /// Watches for the user going somewhere else while a typed request runs.
  private var elsewhere: Any?
  /// The bar is only on screen because of a dictation.
  private var flowOnly = false { didSet { pill.visiting = flowOnly } }
  weak var trackingMenu: NSMenu?
  /// Swoop's own window, once it was opened.
  private(set) var hub: HubWindow?
  private var news = [(text: String, then: String?)]()
  private var courier: Timer?
  /// The phone brought Swoop up, and nobody at the Mac has used it since.
  private(set) var hosting = false
  /// Lets the paired iPhone in.
  private(set) var phone: PhoneLink?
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
    // Hiding Swoop's window doesn't take the box along.
    panel.canHide = false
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
    hotkeys.place = { [weak self] in self?.place ?? .away }
    hotkeys.onFlow = { [weak self] action in self?.act(action) }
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
    session.onDictated = { [weak self] text in self?.pill.insert(text) == true || self?.hub?.insert(text) == true }
    session.onHub = { [weak self] page in self?.openHub(page) }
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
    NotificationCenter.default.addObserver(
      self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    answerBox.side = { [weak self] in self?.side ?? .center }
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
        openPhone(PhoneStore(account: "paired"))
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
  @objc private func settleAnswer() {
    noteDrag()
    answerBox.place()
  }
  /// The box is somewhere Swoop didn't put it, so the person did. It opens there from now on.
  private func noteDrag() {
    let now = panel.frame
    guard panel.isVisible, now.origin != placed.origin || now.size != placed.size, let screen = panel.screen ?? NSScreen.main else { return }
    home = PillLayout.home(dragged: now, in: screen.visibleFrame)
    placed = now
    spot = PillLayout.spot(home: home, in: screen.visibleFrame, screen: screen.name)
  }
  /// Make the pill as big as its words need.
  func fit() {
    guard panel.isVisible else { return }
    // The user dragged it, so it grows from there.
    noteDrag()
    let now = panel.frame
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
    if panel.isVisible || hosting { session.refresh() }
    hub?.model.refresh()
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
  /// What Swoop is doing, for the keys.
  var place: TalkKeys.Place {
    guard panel.isVisible, !flowOnly else { return .away }
    return session.recording ? .talking : .typing
  }
  func act(_ action: TalkKeys.Action) {
    switch action {
    case .none: break
    case .start: session.startFlow()
    case .command: session.commandFlow()
    case .lock:
      if session.flow == nil || session.flow?.cleaning == true { session.startFlow() }
      session.lockFlow()
    case .finish: session.finishFlow()
    case .cancel: session.cancelFlow()
    case .leave: leave()
    case .alone: dictateAlone()
    case .type: type()
    case .talk: talk()
    }
  }
  /// Out of Swoop. Words that were said for a text box still go there first.
  private func leave() {
    session.cancelFlow()
    afterTyping { self.hide() }
  }
  private func afterTyping(_ next: @escaping () -> Void) {
    guard session.typist != nil, !session.draft.isEmpty || session.pumping != nil else { return next() }
    session.finishTyping()
    Task {
      while session.pumping != nil { try? await Task.sleep(for: .milliseconds(30)) }
      next()
    }
  }
  /// Fn is held while Swoop is open: Swoop closes, and the dictation goes on in the app in front.
  /// Something Swoop is still working on goes on too.
  private func dictateAlone() {
    guard place != .away, session.flow != nil else { return }
    guard !session.busy, session.typist == nil else { return yieldKeyboard() }
    reviewPanel.close()
    reviewPanel.contentViewController = nil
    stopFollowing()
    unsent = ""
    pill.endEditing(keeping: false)
    session.clear(dictating: true)
    answerBox.close()
    flowOnly = true
    panel.orderOut(nil)
    panel.orderFrontRegardless()
    pill.sync()
    fit()
  }
  /// Swoop, to type to. Words that were being said come along, so nothing has to be said twice.
  func type() {
    var words = session.flow?.words ?? ""
    if session.flow != nil { session.cancelFlow() }
    if session.recording { words = session.quiet() }
    if words.isEmpty { words = unsent }
    unsent = ""
    // The box in the other app needs the keyboard until its words are in.
    afterTyping {
      self.show()
      if !words.isEmpty, self.pill.typed.isEmpty { self.pill.write(words) }
    }
  }
  /// Swoop, to talk to. The mic stays on for one request after another.
  func talk() {
    // One microphone, one listener: a dictation that is thrown away has to let go of it first.
    let before = session.flow == nil ? nil : session.flowJob
    if let words = session.flow?.words, !words.isEmpty { session.lastFlow = words }
    if session.flow != nil { session.cancelFlow() }
    unsent = pill.typed
    if place == .away { show() }
    Task {
      await before?.value
      guard panel.isVisible, session.flow == nil, !session.recording else { return }
      pill.endEditing()
      if checking { yieldKeyboard() } else { session.listen(keeping: true) }
      pill.sync()
    }
  }

  // MARK: Where the box is

  private static var checkedSpot = PillLayout.Spot.start
  /// Where the person keeps the box. Swoop, its answers and the dictation wave all use it.
  var spot: PillLayout.Spot {
    get {
      if checking { return Self.checkedSpot }
      guard let data = session.preferences.data(forKey: "boxSpot") else { return .start }
      return (try? JSONDecoder().decode(PillLayout.Spot.self, from: data)) ?? .start
    }
    set {
      if checking { Self.checkedSpot = newValue } else { session.preferences.set(try? JSONEncoder().encode(newValue), forKey: "boxSpot") }
    }
  }
  /// The screen it was left on, or the one in use while that isn't connected.
  private var boxArea: NSRect {
    let screens = NSScreen.screens
    let spot = spot
    let screen = screens.first { spot.screen != nil && $0.name == spot.screen }
      ?? screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
  }
  private var side: PillLayout.Side {
    PillLayout.side(home: home, in: (panel.screen ?? NSScreen.main)?.visibleFrame ?? panel.frame)
  }
  private func putBox() {
    let area = boxArea
    home = PillLayout.home(spot, in: area)
    placed = PillLayout.frame(pill.wanted, home: home, in: area)
    panel.setFrame(placed, display: false)
    panel.invalidateShadow()
  }
  /// Back to the bottom of the screen.
  func resetSpot() {
    spot = .start
    if panel.isVisible { putBox() }
    answerBox.place()
  }
  @objc private func screensChanged() {
    guard panel.isVisible else { return }
    putBox()
    answerBox.place()
  }
  /// While Fn dictation runs, the box leaves the keyboard alone. If it was open already, it stays.
  func showFlow(_ on: Bool) {
    if on, !panel.isVisible {
      flowOnly = true
      pill.sync()
      putBox()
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
  static var locked: Bool {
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
      unsent = pill.typed
      pill.endEditing()
      session.listen()
    }
    pill.sync()
  }
  /// Swoop's window, on one of its pages.
  func openHub(_ page: Hub? = nil) {
    let hub = hub ?? HubWindow(HubModel(self))
    self.hub = hub
    hub.open(page, quietly: checking)
  }
  @discardableResult
  func openPhone(_ store: PhoneStore, port: UInt16 = Pairing.port) -> PhoneLink {
    let link = PhoneLink(self, store: store, port: port)
    phone = link
    link.start()
    return link
  }
  func hide() {
    trackingMenu?.cancelTracking()
    trackingMenu = nil
    hotkeys.resetPanel()
    reviewPanel.close()
    reviewPanel.contentViewController = nil
    stopFollowing()
    unsent = ""
    pill.endEditing(keeping: false)
    session.clear()
    session.target = nil
    pill.sync()
    answerBox.close()
    panel.orderOut(nil)
  }
  /// Get ready for a request from the phone. Nothing shows on the Mac yet.
  func host() {
    if !panel.isVisible || flowOnly { hosting = true }
    session.isOpen = true
    session.failed = false
    session.refresh()
    session.prepareModels()
  }
  /// The bar shows what Swoop does for the phone, so it surprises nobody at the Mac. The keyboard
  /// stays where it is.
  func showHosted() {
    if hosting { explainFlow() }
  }
  /// The phone's request is done. The bar goes, but what was said is still remembered.
  func hideHosted() {
    guard hosting, !pill.composing, !panel.isKeyWindow else { return }
    answerBox.close()
    panel.orderOut(nil)
  }
  func show() {
    // Someone is at the Mac, so what the phone asked before doesn't stay in the way.
    if hosting, !panel.isVisible, !session.busy, session.proposal == nil, !session.recording { session.clear() }
    hosting = false
    trackingMenu?.cancelTracking()
    trackingMenu = nil
    session.refresh()
    flowOnly = false
    if !panel.isVisible {
      pill.sync()
      putBox()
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
  {
    // Opening Swoop again from the Finder, the Dock or Spotlight shows its window.
    if !checking { openHub() }
    return false
  }
  func applicationWillTerminate(_ notification: Notification) {
    phone?.shut()
    session.stop()
    session.records.finish()
  }
}

extension NSScreen {
  /// The same for this display every time it is connected.
  var name: String? {
    guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
      let id = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
    else { return nil }
    return CFUUIDCreateString(nil, id) as String?
  }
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
  if CommandLine.arguments.contains("--render-window") {
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    Task { @MainActor in
      do {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        try await HubCheck.pictures(in: folder, delegate, empty: CommandLine.arguments.contains("--empty"))
        exit(0)
      } catch {
        print(error.localizedDescription)
        exit(1)
      }
    }
    withExtendedLifetime(delegate) { app.run() }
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
