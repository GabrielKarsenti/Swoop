import AppKit
import Combine
import Policy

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
  private var keeping: AnyCancellable?
  private var pressure: DispatchSourceMemoryPressure?
  lazy var pill = PillView(session: session)
  lazy var answerBox = AnswerBox(pill: pill)
  /// The top left corner of the small pill.
  var home = NSPoint.zero
  /// Where the mouse holds the box right now, or it is sliding back onto the screen.
  var held: NSPoint?
  var dragging: Bool { held != nil }
  var gliding = false
  /// The report on screen that is about to go, and when.
  var passing: String?
  var farewell: Timer?
  var noticeTime = Notice.time
  /// The report is gone, and the box only stayed because it was being typed in.
  var lingering = false
  /// A switch is only being looked at, so it doesn't matter that a request is running.
  var asking = false
  /// Words typed in the box before the mic came on.
  var unsent = ""
  let checking = CommandLine.arguments.contains("--check-shortcuts")
  private var permissionRetry: Timer?
  /// Watches for the user going somewhere else while a typed request runs.
  private var elsewhere: Any?
  /// Swoop left the screen while a request goes on. It comes back when that is over, or needs an answer.
  private(set) var tucked = false
  /// Swoop wasn't on the screen when the talking began.
  var wasAway = false
  /// Both were tapped once, and the box waits a moment for the second tap.
  private var slipped: Task<Void, Never>?
  weak var trackingMenu: NSMenu?
  /// Swoop's own window, once it was opened.
  private(set) var hub: HubWindow?
  var news = [(text: String, then: String?)]()
  private var courier: Timer?
  /// The phone brought Swoop up, and nobody at the Mac has used it since.
  private(set) var hosting = false
  /// Lets the paired iPhone in.
  private(set) var phone: PhoneLink?
  /// Takes requests from other apps on this Mac.
  private(set) var desk: Desk?
  /// Checks and pictures of the window leave the Mac and the person's chats alone.
  nonisolated static let isTrial = CommandLine.arguments.contains { $0.hasPrefix("--check") || $0.hasPrefix("--render") }
  /// Where Swoop keeps what it has to know after a restart. A test copy has its own place.
  static var own: URL {
    #if LAB
      return Lab.folder
    #else
      return Worker.root
    #endif
  }
  let plans = Plans()
  private(set) lazy var noctal = Noctal(plans)
  private(set) lazy var chats = ChatBook.usual
  /// The note in which the person ticks what Swoop may do. None in a copy that only runs checks.
  var controls: ControlsNote?
  /// What goes on by itself next to everything else.
  private(set) lazy var overseer = Overseer(
    Self.isTrial ? nil : Self.own.appendingPathComponent("standing.json"),
    // It says when Claude or ChatGPT waits until the person ends that. Saying yes for them has to be turned on.
    starts: [Standing(.alert(.claude), at: Date()), Standing(.alert(.chatgpt), at: Date())])
  /// What Swoop is doing, in the one place everything shows it from.
  let now = Now()
  var stateWatch: AnyCancellable?
  var barLook = ""
  var dockLook = Doing.closed
  var nextUp: Timer?
  /// What is on the disk about the running request, and how often it went on by itself.
  var marked: Unfinished?
  var tries = 0
  /// The disk says that Swoop is in the middle of something. Nil until it said anything.
  var isMarked: Bool?
  /// It opened again in the middle of something and hasn't decided yet whether it goes on, so nothing else in line begins.
  var deciding = false
  private var ending: DispatchSourceSignal?
  /// Another Swoop follows in a moment, so the Mac stays awake in between.
  private var isHandingOver = false
  private var isLeaving = false
  var closing = false
  /// The other computers this Mac controls. Checks never see the paired ones, and a test copy has its own.
  private(set) lazy var computers = Computers(Self.isTrial ? nil : ComputerStore(account: Self.own == Worker.root ? "paired" : "lab"))
  /// Posts shared from the iPhone.
  private(set) lazy var inbox = Inbox(
    Self.isTrial ? nil : Self.own.appendingPathComponent("shared.json"), drop: Self.isTrial ? nil : Inbox.cloud.appendingPathComponent("Swoop", isDirectory: true),
    // A test copy keeps to its own folder.
    keep: Self.own == Worker.root ? Inbox.originals : Self.own.appendingPathComponent("Original Files", isDirectory: true),
    preferences: Self.isTrial ? UserDefaults(suiteName: "local.swoop.assistant.trial")! : session.preferences, home: { [session] in session.mind.folder })
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    Access.use(session.reach)
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = StateIcon.bar(.idle)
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
    // It moves itself, so it can be taken hold of anywhere.
    panel.isMovableByWindowBackground = false
    panel.onDrag = { [weak self] in self?.drag($0) }
    panel.hasLetters = { [weak self] in self?.pill.hasLetters(at: $0) == true }
    answerBox.panel.onDrag = { [weak self] in self?.drag($0) }
    answerBox.onClose = { [weak self] in self?.closeAnswer() }
    answerBox.onAnswer = { [weak self] in self?.decide($0, $1) }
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
    pill.onEscape = { [weak self] in self?.escape() }
    pill.onSync = { [weak self] in
      self?.fit()
      self?.answerBox.update()
      self?.stayOpen()
      self?.watchNotice()
      self?.untuck()
    }
    pill.onEnter = { [weak self] in
      self?.hosting = false
      self?.follow()
    }
    hotkeys.onOpen = { [weak self] in self?.show() }
    hotkeys.onVoice = { [weak self] in self?.toggleVoice() }
    hotkeys.onHide = { [weak self] in self?.hide() }
    hotkeys.onEscape = { [weak self] in self?.escape() }
    hotkeys.works = { [weak self] in self?.isWorking == true }
    hotkeys.isBusy = { [weak self] in
      guard let self else { return false }
      return self.isWorking && !(self.pill.hasTypingFocus && self.panel.isKeyWindow)
    }
    hotkeys.isListening = { [weak self] in self?.session.recording == true }
    hotkeys.place = { [weak self] in self?.place ?? .away }
    hotkeys.onControl = { [weak self] action in self?.act(action) }
    hotkeys.learnsKeys = { [weak self] in self?.session.coach.isOn == true }
    hotkeys.onKey = { [weak self] key in self?.session.coach.heard(key) }
    session.onAwake = { [weak self] wish in try await self?.grant(wish) ?? "" }
    session.others = { [weak self] in self?.computers.all.map(\.name) ?? [] }
    session.onElsewhere = { [weak self] elsewhere, onStatus in
      guard let computer = self?.computers.named(elsewhere.computer) else { throw Problem("That computer isn’t paired any more.") }
      let said = try await computer.ask(elsewhere.request, onStatus: onStatus)
      if computer.state.question != nil { self?.openHub(.computers) }
      return said
    }
    session.onStanding = { [weak self] wish in self?.grant(wish) }
    session.onHub = { [weak self] page in self?.openHub(page) }
    session.onSetting = { [weak self] setting, on in self?.change(setting, to: on) }
    session.onSaved = { [weak self] ask in self?.inbox.answer(ask) }
    session.hasSaved = { [weak self] ask in self?.inbox.find(ask).isEmpty == false }
    session.onReach = { [weak self] reach in self?.change(reach) }
    session.onYield = { [weak self] in self?.yieldKeyboard() }
    session.composing = { [weak self] in self?.pill.composing == true }
    session.waiting.onNews = { [weak self] text, then in
      self?.news.append((text, then))
      self?.deliver()
    }
    session.waiting.isFree = { [weak self] in self?.isFree == true }
    session.waiting.canShow = { [weak self] in
      guard let self else { return false }
      return (session.works || session.typist != nil) && panel.isVisible && Self.isSeen
    }
    session.waiting.onAside = { [weak self] text in
      self?.session.chime()
      self?.session.say(aside: text)
    }
    session.waiting.onLate = { [weak self] text, before in
      guard let session = self?.session else { return }
      session.queue.insert(text, at: min(before, session.queue.count))
      session.isQueueHeld = true
    }
    session.waiting.onEvent = { [weak self] title, detail in self?.overseer.note(.watched, title, detail) }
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
    // An update or `kill` ends Swoop the way Quit does, so what is running gets kept. The empty handler only keeps
    // macOS from ending it at once, and doesn't carry over to what Swoop starts.
    signal(SIGTERM) { _ in }
    ending = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    ending?.setEventHandler { [weak self] in
      self?.isHandingOver = true
      Self.quit()
    }
    ending?.resume()
    if checking {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [self] in
        Task { @MainActor in exit(await self.checkShortcuts() ? 0 : 1) }
      }
    } else if CommandLine.arguments.contains("--check-mic") {
      Task { @MainActor in exit(await self.checkMicrophone() ? 0 : 1) }
    } else if let spot = CommandLine.arguments.firstIndex(of: "--check-computers") {
      let link = CommandLine.arguments.dropFirst(spot + 1).first ?? ""
      Task { @MainActor in exit(await self.checkComputers(link) ? 0 : 1) }
    } else if CommandLine.arguments.contains("--check-call") {
      Task { @MainActor in exit(await self.checkCall() ? 0 : 1) }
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
        openNoctal()
        openPhone(PhoneStore(account: "paired"))
        openDesk()
        openInbox()
        openOverseer()
        followState()
        resume()
      #endif
    }
  }
  func windowDidResignKey(_ notification: Notification) {
    hotkeys.resetPanel()
    leaveIfIdle()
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
    guard panel.isVisible, !session.recording, !session.settling, session.pumping == nil, session.typist == nil, !session.openBox else { return false }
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
      // What was typed before they talked is still there.
      if !self.unsent.isEmpty, self.pill.typed.isEmpty { self.pill.write(self.unsent) }
      self.unsent = ""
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
  /// Make the pill as big as its words need.
  func fit() {
    guard panel.isVisible, !dragging, !gliding else { return }
    let now = panel.frame
    let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? now
    let next = PillLayout.frame(pill.wanted, home: home, in: screen)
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
    hotkeys.forgetControl()
    slept = ProcessInfo.processInfo.systemUptime
    // Nothing can go on without a screen. The request waits for a word then, as after a restart, and what
    // nobody has read yet is said again.
    let left = session.unfinished, isPrivate = session.isPrivate
    let unread = session.unread.isEmpty ? unseen : session.unread
    if session.works { session.closeReply("Your Mac went to sleep before this was done.", failed: true) }
    hide()
    // What is in line may need what was running, and nobody expects it to begin when the Mac wakes up.
    if !session.queue.isEmpty { session.isQueueHeld = true }
    session.unloadModels()
    if !unread.isEmpty { news.insert((unread, nil), at: 0) }
    if isPrivate { news.append(("Your Mac went to sleep in the middle of a request with a password or a code in it. I don’t keep those, so ask again if you still want it.", nil)) }
    if var left, !left.words.isEmpty {
      let older = session.offered.map(makeRoom)
      // The queue itself is still here.
      (left.next, left.isHeld, left.slept) = ([], true, true)
      session.offered = left
      news.append((left.story, nil))
      if let older { news.append((older, nil)) }
    }
    deliver()
  }
  /// The answer or the problem on the screen, when nobody touched the Mac since it came up. They may have left before that.
  private var unseen: String {
    guard !session.works, phone?.watching != true, phone?.calling != true else { return "" }
    // What was asked from the phone was read there, and what has a password in it is never written down.
    guard !hosting, session.asker.isEmpty, Unfinished.mayKeep(session.question), Unfinished.mayKeep(session.shown) else { return "" }
    let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    return idle > ProcessInfo.processInfo.systemUptime - session.lastDone ? session.shown : ""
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
    guard panel.isVisible else { return .away }
    if phone?.callsHere == true { return .calling }
    return session.recording ? .talking : .typing
  }
  func act(_ action: TalkKeys.Action) {
    // The box may still be there from the first of two taps.
    let isSecond = slipped != nil
    if action != .none {
      slipped?.cancel()
      slipped = nil
    }
    switch action {
    case .none: break
    case .type: type()
    case .leave: leave()
    case .talk:
      // From another app, the box comes up without taking the keyboard.
      if !isSecond { wasAway = !panel.isVisible }
      if !panel.isVisible { appear() }
      talk()
      if !checking { session.prepareModels() }
    case .rest: stopTalking()
    case .drop: dropTalking()
    case .slip: slip()
    case .call:
      if phone?.callsHere == true { phone?.hangUp() } else { call() }
    }
  }
  /// Hands-free: Swoop listens and answers out loud until they hang up. The keyboard stays with the app in front.
  func call() {
    guard !checking, let phone, !phone.callsHere else { return }
    if !panel.isVisible { appear() }
    hosting = false
    session.refresh()
    // This says what is missing, and asks for it.
    guard session.mic else { return session.listen() }
    if pill.hasTypingFocus || !pill.typed.isEmpty { unsent = pill.typed }
    pill.endEditing(keeping: false)
    phone.callHere()
    pill.sync()
  }
  /// They hung up. The box goes if it came for the call and nothing is left to see.
  func callEnded(_ trouble: String? = nil, then rest: String = "") {
    defer { pill.sync() }
    if let trouble {
      session.failed = true
      session.status = "The call ended. " + trouble
      return
    }
    guard panel.isVisible else { return }
    if !rest.isEmpty {
      follow()
      return session.enter(rest)
    }
    if session.works || session.pumping != nil || session.proposal != nil { return follow() }
    if wasAway, unsent.isEmpty, !pill.hasTypingFocus { hide() } else { type() }
  }
  /// Something runs or is being typed.
  private var isWorking: Bool { session.works || session.pumping != nil }
  /// One Escape. In the seconds before something is sent it has to mean no.
  func escape() {
    if session.counting { hide() } else { leave() }
  }
  /// Off the screen. A request that is running goes on, and Swoop comes back with what came of it.
  private func leave() {
    if phone?.callsHere == true { phone?.endCall(nil) }
    if session.recording { _ = session.quiet() }
    // A question that nobody can see would wait forever, so leaving is a no to it.
    guard isWorking, session.proposal == nil, session.pursuit?.question == nil else {
      return afterTyping { self.hide() }
    }
    stopFollowing()
    unsent = ""
    pill.endEditing(keeping: false)
    answerBox.close()
    panel.orderOut(nil)
    tucked = true
  }
  private func untuck() {
    guard tucked, session.proposal != nil || session.pursuit?.question != nil || !session.works && session.pumping == nil else { return }
    tucked = false
    // Nothing to read, so there is no reason to come back.
    guard session.proposal != nil || session.pursuit?.question != nil || !session.message.isEmpty else { return hide() }
    present()
  }
  private func afterTyping(_ next: @escaping () -> Void) {
    guard session.typist != nil, !session.draft.isEmpty || session.pumping != nil else { return next() }
    session.finishTyping()
    Task {
      while session.pumping != nil { try? await Task.sleep(for: .milliseconds(30)) }
      next()
    }
  }
  /// Swoop, to type to. Words that were being said come along, so nothing has to be said twice.
  func type() {
    if phone?.callsHere == true { phone?.endCall(nil) }
    var words = session.recording ? session.quiet() : ""
    if words.isEmpty { words = unsent }
    unsent = ""
    // The box in the other app needs the keyboard until its words are in.
    afterTyping {
      self.show()
      if !words.isEmpty, self.pill.typed.isEmpty { self.pill.write(words) }
    }
  }
  /// Swoop, to talk to, for as long as Control and Option are down. It does one thing after another meanwhile.
  func talk() {
    guard panel.isVisible, !session.recording else { return }
    hosting = false
    unsent = pill.typed
    pill.endEditing(keeping: false)
    if checking { yieldKeyboard() } else { session.listen(keeping: true) }
    pill.sync()
  }
  /// Control and Option were a shortcut or a slip, so nothing that was heard counts.
  private func dropTalking() {
    guard panel.isVisible, session.recording else { return }
    _ = session.quiet()
    putBack()
  }
  /// The same, but they may be about to tap both again, so a box that just came up doesn't blink.
  private func slip() {
    guard panel.isVisible, session.recording else { return }
    guard wasAway else { return dropTalking() }
    _ = session.quiet()
    slipped = Task { [weak self] in
      try? await Task.sleep(for: .seconds(TalkKeys.both + 0.1))
      guard !Task.isCancelled, let self else { return }
      self.slipped = nil
      if self.panel.isVisible, !self.session.recording, !self.pill.hasTypingFocus { self.putBack() }
    }
  }
  private func putBack() {
    guard wasAway else { return type() }
    if session.works || session.pumping != nil || session.proposal != nil { leave() } else { hide() }
  }
  /// The keys came up. The last words still count, and then the box is there to type in again.
  func stopTalking() {
    guard panel.isVisible else { return }
    follow()
    let listening = session.utterance
    Task {
      // People let go during the last word, so listen a moment longer.
      try? await Task.sleep(for: .milliseconds(200))
      if session.recording, session.utterance == listening { session.release() }
      pill.sync()
    }
    pill.sync()
  }

  // MARK: Where the box is

  private static var checkedSpot = PillLayout.Spot.start
  /// Where the person keeps the box. Swoop and its answers use it.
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
    panel.setFrame(PillLayout.frame(pill.wanted, home: home, in: area), display: false)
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
  /// The box comes up to show something. The keyboard stays with the app in front.
  func present() {
    tucked = false
    if !panel.isVisible {
      pill.sync()
      putBox()
      panel.orderFrontRegardless()
      fit()
    }
    session.wake()
    session.isOpen = true
    pill.endEditing()
    pill.sync()
  }
  /// A request that comes from somewhere else than the box. The bar shows what happens.
  func request(_ text: String) {
    present()
    session.failed = false
    session.refresh()
    session.prepareModels()
    if Rules.isStop(text) || session.works && Ear.onlyStops(text) {
      session.take([Rules.stopsAll(text) ? .halt : .stop])
    } else if let yes = Ear.confirms(text), session.proposal != nil || ShortAnswer(text) != .goOn || session.about(.goOn) == nil {
      // “Go ahead” is also a “go on”, for what waits for one.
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
    guard !news.isEmpty else { return }
    guard isFree else {
      courier = Timer.scheduledTimer(withTimeInterval: Self.locked ? 3 : 1, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated { self?.deliver() }
      }
      return
    }
    // Everything there is to say at once, so nothing takes the place of something nobody has read yet.
    let text = news.map { session.current($0.text) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    let then = news.compactMap(\.then).first
    news = []
    guard !text.isEmpty || then != nil else { return }
    present()
    if !text.isEmpty { session.chime() }
    if let then {
      session.early = then.trimmingCharacters(in: .whitespacesAndNewlines)
      // The request takes the place of whatever nobody has read yet, so that stays in view next to it.
      let all = [text, session.shown].filter { !$0.isEmpty }.joined(separator: "\n\n")
      request(then)
      if !all.isEmpty { session.say(aside: all, isNews: true) }
    } else {
      session.announce(text)
      pill.sync()
    }
  }
  /// Nobody is in the middle of anything, so Swoop may say or start something by itself.
  private var isFree: Bool {
    !session.busy && session.proposal == nil && session.typist == nil && session.pumping == nil && !pill.composing && Self.isSeen
      // What is there goes away when the Mac falls asleep.
      && ProcessInfo.processInfo.systemUptime - slept > 5
  }
  /// Nobody sees anything on a dark or locked screen.
  private static var isSeen: Bool { !locked && CGDisplayIsAsleep(CGMainDisplayID()) == 0 }
  /// When the screen last went dark. This clock stands still while the Mac sleeps.
  private var slept = -100.0
  static var locked: Bool {
    #if LAB
      if let double = Lab.lock { return double.isLocked }
    #endif
    return Machine.isLocked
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
    hosting = false
    if phone?.callsHere == true {
      phone?.hangUp()
    } else if session.recording {
      session.release()
    } else {
      wasAway = false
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
    if !checking { openMainMenu() }
    hub.open(page, quietly: checking)
    showDock()
  }
  @discardableResult
  func openPhone(_ store: PhoneStore, port: UInt16 = Pairing.port) -> PhoneLink {
    let link = PhoneLink(self, store: store, port: port)
    phone = link
    link.start()
    return link
  }
  func grant(_ wish: AwakeWish) async throws -> String {
    switch wish {
    case .keep(let rule), .noctal(true, .some(let rule)):
      try await noctal.keep(rule)
      return "Your Mac stays awake " + rule.story() + "."
    case .noctal(true, nil):
      try await noctal.done(.on)
      return "Your Mac stays awake " + (noctal.rule?.story() ?? noctal.state.rule.story) + "."
    case .allow, .noctal(false, _):
      let was = noctal.rule != nil
      try await noctal.allow()
      return was ? "Your Mac can sleep again." : "Swoop isn’t keeping your Mac awake."
    case .ask:
      guard let rule = noctal.rule else { return "Noctal is off. It isn’t keeping your Mac awake." }
      return "Noctal is on. Your Mac stays awake " + rule.story() + (rule.thenSleep && rule.hasEnd ? ", and then it sleeps." : ".")
    case .sleep:
      try await noctal.sleepNow()
      return "Your Mac is going to sleep."
    case .open(let window):
      guard let window else {
        openHub(.awake)
        return "Noctal is part of Swoop now. Here it is."
      }
      noctal.host?.show(window)
      return window == .phone ? "Opened Noctal for iPhone." : "Opened Noctal’s \(window)."
    case .lock:
      guard Machine.lock() else { throw Problem("macOS didn’t lock your Mac.") }
      return "Locked your Mac."
    }
  }
  /// The moon in the menu bar, and all that keeps the Mac awake.
  func openNoctal() {
    noctal.onNews = { [weak self] text in self?.session.waiting.onNews?(text, nil) }
    noctal.onWindow = { [weak self] in self?.openMainMenu() }
    noctal.isFollowed = { [weak self] in self?.phone?.devices.isEmpty == false }
    keeping = noctal.$rule.receive(on: RunLoop.main).sink { [weak self] _ in
      MainActor.assumeIsolated {
        self?.showState()
        self?.phone?.update()
      }
    }
    noctal.start(session.preferences)
    follow(StartOptions.among(CommandLine.arguments))
    DistributedNotificationCenter.default().addObserver(forName: Self.optionNews, object: nil, queue: .main) { [weak self] news in
      let options = (news.object as? String)?.split(separator: " ").map(String.init) ?? []
      MainActor.assumeIsolated { self?.follow(options) }
    }
  }
  /// A test copy and the real one don't hear each other.
  #if LAB
    nonisolated static let optionNews = Notification.Name(StartOptions.news + ".lab")
  #else
    nonisolated static let optionNews = Notification.Name(StartOptions.news)
  #endif
  /// The process of this same app that was open before this one.
  static var first: pid_t? {
    guard let own = Bundle.main.bundleIdentifier else { return nil }
    let place = Bundle.main.bundleURL.resolvingSymlinksInPath()
    let started = NSRunningApplication.current.launchDate ?? .now
    return NSRunningApplication.runningApplications(withBundleIdentifier: own).first {
      $0 != .current && !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath() == place && ($0.launchDate ?? .distantPast) < started
    }?.processIdentifier
  }
  /// Does what Swoop was started with. It waits for Noctal, which first goes on with what was on before.
  private func follow(_ options: [String]) {
    guard !Self.isTrial, noctal.host != nil else { return }
    let wishes = StartOptions.wishes(options)
    guard !wishes.isEmpty else { return }
    Task {
      await noctal.opening?.value
      for wish in wishes {
        do { _ = try await grant(wish) } catch { session.waiting.onNews?(error.localizedDescription, nil) }
      }
    }
  }
  /// Copy, Paste and Close only work in a window while there is a main menu.
  private func openMainMenu() { if NSApp.mainMenu == nil { NSApp.mainMenu = HubWindow.menu(self, #selector(openSettings)) } }
  @objc private func openSettings() { openHub(.settings) }
  /// Reads shared posts while nobody needs Swoop and the screen can be seen.
  func openInbox() {
    inbox.isBusy = { [weak self] in
      guard let session = self?.session else { return true }
      return session.busy || session.recording || session.speaking || session.chatting || self?.isPaused == true
    }
    inbox.onReady = { [weak self] title in self?.overseer.note(.finished, "Made a note from what you shared", title) }
    inbox.blocked = {
      if Self.locked { return "Waits until your Mac is unlocked." }
      return CGDisplayIsAsleep(CGMainDisplayID()) != 0 ? "Waits until your Mac’s screen is on." : nil
    }
    inbox.onModel = { [weak self] in self?.session.model.cancel() }
    inbox.start()
  }
  /// Goes on with what the person set up, next to whatever else Swoop does.
  func openOverseer() {
    overseer.isLocked = { Self.locked }
    overseer.isUnseen = { !Self.isSeen }
    overseer.onNews = { [weak self] text in self?.tell(text) }
    overseer.start()
    followControls()
  }
  @discardableResult
  func openDesk(in folder: URL = Worker.root) -> Desk {
    let new = Desk(self, folder: folder)
    desk = new
    return new
  }
  func hide() {
    if phone?.callsHere == true { phone?.endCall(nil) }
    trackingMenu?.cancelTracking()
    trackingMenu = nil
    hotkeys.resetPanel()
    reviewPanel.close()
    reviewPanel.contentViewController = nil
    stopFollowing()
    unsent = ""
    tucked = false
    pill.endEditing(keeping: false)
    session.clear()
    session.target = nil
    pill.sync()
    answerBox.close()
    panel.orderOut(nil)
  }
  /// Get ready for a request from the phone. Nothing shows on the Mac yet.
  func host() {
    if !panel.isVisible { hosting = true }
    session.isOpen = true
    session.failed = false
    session.refresh()
    session.prepareModels()
  }
  /// The bar shows what Swoop does for the phone, so it surprises nobody at the Mac. The keyboard
  /// stays where it is.
  func showHosted() {
    if hosting { present() }
  }
  /// Goes on with a request from before, because someone at the Mac said so.
  func goOn(_ old: Unfinished) {
    showWork()
    session.goOn(old)
  }
  /// Someone at the Mac began it, so the bar shows how it goes.
  func showWork() {
    hosting = false
    present()
  }
  /// The phone's request is done. The bar goes, but what was said is still remembered. News that came meanwhile
  /// stays, since it is for whoever is at the Mac too.
  func hideHosted() {
    guard hosting, session.unread.isEmpty, !pill.composing, !panel.isKeyWindow else { return }
    answerBox.close()
    panel.orderOut(nil)
  }
  func show() {
    appear()
    panel.makeKeyAndOrderFront(nil)
    if !checking { session.prepareModels() }
    pill.beginEditing()
    fit()
  }
  /// The box is there, and the keyboard stays where it is.
  private func appear() {
    // Someone is at the Mac, so what the phone asked before doesn't stay in the way.
    if hosting, !panel.isVisible, !session.busy, session.proposal == nil, !session.recording { session.clear() }
    hosting = false
    lingering = false
    session.wake()
    trackingMenu?.cancelTracking()
    trackingMenu = nil
    session.refresh()
    tucked = false
    if !panel.isVisible {
      pill.sync()
      putBox()
    }
    panel.orderFrontRegardless()
    session.isOpen = true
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
  /// Not from inside the main queue: macOS waits in there until Swoop is ready, and then nothing else on it would run.
  /// Also while a menu is open.
  static func quit() { RunLoop.main.perform(inModes: [.common]) { NSApp.terminate(nil) } }
  /// What Noctal changed about the Mac is put back first.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard noctal.host != nil else { return .terminateNow }
    guard !isLeaving else { return .terminateCancel }
    isLeaving = true
    Task {
      let isReady = await noctal.leave(handsOver: isHandingOver)
      (isLeaving, isHandingOver) = (false, false)
      if !isReady { session.waiting.onNews?("I’m staying open, because your Mac can’t sleep normally yet. I keep trying to fix that.", nil) }
      sender.reply(toApplicationShouldTerminate: isReady)
    }
    return .terminateLater
  }
  func applicationWillTerminate(_ notification: Notification) {
    Desktop.letGo()
    // What is running goes on when Swoop opens again, and it asks again then for what waits for a word.
    bookmark()
    let left = [session.isPrivate ? "" : session.unread.isEmpty ? unseen : session.unread] + news.map(\.text)
    session.waiting.keep(left.map(Asks.report).filter { !$0.isEmpty }.joined(separator: "\n\n"), at: session.announced)
    mark(false)
    closing = true
    overseer.stop()
    controls?.stop()
    phone?.endCall(nil)
    phone?.shut()
    desk?.shut()
    inbox.stop()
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
  if let flag = CommandLine.arguments.firstIndex(of: "--check-standing") {
    app.setActivationPolicy(.accessory)
    let arguments = Array(CommandLine.arguments[(flag + 1)...])
    Task { @MainActor in
      do {
        try await StandingCheck.run(arguments)
        exit(0)
      } catch {
        if let folder = arguments.dropFirst().first { try? error.localizedDescription.write(toFile: folder + "/error.txt", atomically: true, encoding: .utf8) }
        exit(1)
      }
    }
    app.run()
    return
  }
  if let flag = CommandLine.arguments.firstIndex(of: "--check-sign-in") {
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        try await SharedCheck.signIn(Array(CommandLine.arguments[(flag + 1)...]))
        exit(0)
      } catch {
        print(error.localizedDescription)
        exit(1)
      }
    }
    app.run()
    return
  }
  // Prints what uses the Mac, the way the brain gets it.
  if CommandLine.arguments.contains("--usage") {
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
      print(await UsageReader.read().text)
      exit(0)
    }
    app.run()
    return
  }
  if let flag = CommandLine.arguments.firstIndex(where: { ["--check-shared", "--check-notes"].contains($0) }) {
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
      do {
        let rest = Array(CommandLine.arguments[(flag + 1)...])
        if CommandLine.arguments[flag] == "--check-notes" { try await SharedCheck.notes(rest) } else { try await SharedCheck.run(rest) }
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
  let options = StartOptions.among(CommandLine.arguments)
  // Two would undo each other's work, so the one that is open goes on. The menu bar can open a second one by
  // itself, when an icon changes just as its app quits. One that is quitting gets a moment to be gone.
  if !AppDelegate.isTrial, let first = AppDelegate.first {
    if !options.isEmpty {
      DistributedNotificationCenter.default().postNotificationName(
        AppDelegate.optionNews, object: options.joined(separator: " "), userInfo: nil, deliverImmediately: true)
      print("Passed on to the Swoop that is already open.")
      return
    }
    for _ in 0..<30 where kill(first, 0) == 0 { usleep(100_000) }
    if kill(first, 0) == 0 { return print("Swoop is already open.") }
  }
  let delegate = AppDelegate()
  app.delegate = delegate
  withExtendedLifetime(delegate) { app.run() }
}
