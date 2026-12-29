import AVFoundation
import AppKit
import Combine
import Policy

enum Mode: String, CaseIterable, Identifiable {
  case auto = "Auto"
  case ask = "Ask"
  case guide = "Guide"
  case assist = "Assist"
  case steps = "Steps"
  var id: String { rawValue }
}
@MainActor
final class Session: ObservableObject {
  typealias Executor = @MainActor (Proposal, Bool) async throws -> Outcome
  let runStep: Executor
  let preferences: UserDefaults
  let notebook: Notebook
  let layouts: LayoutStore
  /// Swoop's own memory: Markdown notes the user can edit.
  let mind: Mind
  let coach: TypingCoach
  /// Timers and windows being watched.
  let waiting: Waiting
  /// What was dictated and asked, and the numbers in Swoop's window.
  let records: Records
  /// What the person sounds like, so others can be left out.
  let known: KnownVoice
  /// Requests since Swoop started, oldest first, for the up arrow.
  private(set) var asked = [String]()
  func keep(_ text: String) {
    guard Lessons.savable(text) || text.split(separator: " ").count < 3 && !text.contains(where: \.isNumber) else { return }
    asked.removeAll { $0 == text }
    asked = Array((asked + [text]).suffix(40))
  }
  func forget() { asked = [] }
  /// What there is to read: an answer, news, or why something didn't work.
  var shown: String { current(failed ? status : answered ? result : "") }
  /// News that came by itself, so maybe nobody has seen it.
  var unread: String { lasting ? shown : current(carried) }
  /// News that came up next to a request. Nobody may have read it there, so it comes back once that is over.
  private(set) var carried = ""
  /// They said something or closed it, so they are here and saw it.
  func sawNews() { carried = "" }
  /// The next in line would only take it away again, so it waits for the last one.
  func bringBack() {
    guard !carried.isEmpty, !works, soon == nil, typist == nil else { return }
    let text = current(carried)
    carried = ""
    guard !text.isEmpty else { return }
    // Once is enough.
    if text.contains(current(besides)) { endAside() }
    announce(text)
    // A “no” now may be about what just ended. For what this asks, they have to say the words it names.
    questions.getCompany()
  }
  /// Something the user was waiting for, shown like an answer.
  func announce(_ text: String) {
    // What is there already stays below it. Nobody may have read that yet.
    let old = shown
    if !lasting || old.isEmpty { announced = Date() }
    ask(in: text)
    failed = false
    lasting = true
    prompt = ""
    completed = []
    result = old.isEmpty || old == text ? text : old.hasPrefix(text + "\n\n") ? old : text + "\n\n" + old
    answered = true
    status = "Done"
    #if LAB
      Lab.sent.append("news: " + text)
    #endif
  }
  let brain = Brain()
  /// Tells what something typed in the middle of a request is, next to the one that works on it.
  let sorter = Brain(.sorting, for: .small)
  /// Messages it still has to look at, the request each was typed for, and how often something was stopped before.
  /// No step runs until they are sorted.
  var typed = [(text: String, task: UUID, stops: Int)]()
  let driver = Driver()
  /// Where each display lies, from the last time the brain looked at all of them.
  var displays = [CGRect]()
  /// The request the brain is working on now.
  var pursuit: Pursuit?
  /// Things the user said while that was going on.
  var steering = [String]()
  /// “Sending in 3…” is on screen.
  var counting = false
  /// Goes up each time the user stops something, so requests from before it don't run.
  var stops = 0
  /// Whether the user is typing in the bar right now.
  var composing: (() -> Bool)?
  /// Swoop is holding a live chat.
  var chatting: Bool { pursuit?.chat != nil }
  var scene: Scene?
  /// The last few requests and what came of them, so “open it” makes sense.
  var conversation = Conversation()
  /// The mic picked up words that weren't meant for Swoop.
  var overheard = false
  /// Looks at words from a phone before anything else does, with whether they are complete. True
  /// means they are taken care of.
  var onFar: ((String, Bool) -> Bool)?
  /// Whether words from a phone are only what Swoop is saying there right now.
  var isEcho: ((String) -> Bool)?
  /// Whoever calls presses to talk and presses again when they are done, so a pause ends nothing.
  var takesTurns = false
  /// On such a call Swoop tells by itself when they are done, from the words and the silence. They can still press.
  var guessesEnd = false
  /// The user said to stop listening.
  var onSleep: (() -> Void)?
  /// What was showing before the current request.
  var showed = (result: "", answered: false, questions: Questions())
  var lastProject: String?
  /// What was typed last, for “send it”.
  var lastTyped: (pid: pid_t, text: String)?
  /// A box was found for the user, so their next words are text.
  var openBox = false
  /// That text is a prompt, so it goes when they are done.
  var openPrompt = false
  /// The mic turned itself off after half a minute, maybe in the middle of a sentence.
  var cutOff = false
  /// Why the brain couldn't help, said once.
  var notice = ""
  /// The last answer came from the brain, so it may be mentioned to it again.
  var shareable = false
  /// This request typed a password, so its words are dropped at the end.
  var sealed = false
  /// The last request in the history still waits for what came of it.
  var replying = false
  var lastDone = -100.0
  /// When they last said yes to something.
  var saidYes = -100.0
  /// Show a page of Swoop's own window.
  var onHub: ((Hub) -> Void)?
  /// “Keep my Mac awake”, in the person's own words. Another app can't ask for it.
  var onAwake: ((AwakeWish) async throws -> String)?
  /// The names of the paired other computers, and what sends a request to one of them.
  var others: (() -> [String])?
  var onElsewhere: ((Elsewhere, @escaping (String) -> Void) async throws -> String)?
  /// Change one of Swoop's own switches, or how much it does without asking. Says what happened.
  var onSetting: ((OwnSetting, Bool) -> String?)?
  /// Finds something they shared, and opens its note.
  var onSaved: ((SavedSearch.Ask) -> String?)?
  /// Whether anything they shared fits that.
  var hasSaved: ((SavedSearch.Ask) -> Bool)?
  var onReach: ((OwnReach) -> String?)?
  /// An alarm or news the person was waiting for. It stays until they saw it.
  var lasting = false
  var announced = Date()
  /// The request the result belongs to.
  var question = ""
  /// When the box went away by itself.
  var rested: Double?
  /// The mic was turned on to stay on, whatever the setting says.
  var keeps = false
  /// The mic went off, and the last words are still being read.
  @Published var settling = false
  /// Something said while a task runs. The task's own words come back after it.
  var aside: String { visible(besides) }
  @Published private var besides = ""
  /// The newest part of it.
  private(set) var newestAside = ""
  private var asideEnds: Task<Void, Never>?
  /// It only answers what they just said, so it goes when they say “stop”.
  private var asideIsReply = false
  func say(aside text: String, isReply: Bool = false, isNews: Bool = false) {
    // A reminder nobody may have read yet stays below it.
    let old = current(besides), unread = asideIsReply || text.contains(old) ? "" : old
    if !isReply { ask(in: text) }
    if isNews { carried = carried.isEmpty || text.contains(carried) ? text : text + "\n\n" + carried }
    newestAside = text
    besides = unread.isEmpty ? text : text + "\n\n" + unread
    asideIsReply = isReply && unread.isEmpty
    asideEnds?.cancel()
    // Long enough to read it.
    let time = min(24, max(6, Double(besides.count) / 14))
    let asked = askedAt
    asideEnds = Task {
      try? await Task.sleep(for: .seconds(time))
      guard !Task.isCancelled else { return }
      endAside()
      // Its question isn't on the screen while the request goes on, so a “no” isn't the answer to it.
      if works, askedAt == asked { questions.getCompany() }
    }
  }
  private func endAside() {
    asideEnds?.cancel()
    (besides, newestAside, asideIsReply) = ("", "", false)
  }
  func dropReply() { if asideIsReply { endAside() } }
  /// Swoop works on a request, or shows a step of it that waits for a yes.
  var works: Bool { busy || proposal != nil }
  /// A step is pressing or typing right now. A dictation waits for the end of it before it types.
  var stepping = false
  /// The person said to hold still. The request is not over, and goes on where it was.
  @Published var isHeld = false {
    didSet {
      if isHeld { strayed = true } else { questions.close(.hold) }
      if oldValue, !isHeld { dropReply() }
      stayAwake()
    }
  }
  /// They paused this request, so another app in front doesn't mean that they took over.
  var strayed = false
  /// The app they went to meanwhile. It is in front again when the request is over.
  var theirs: pid_t?
  /// Requests that come after the one that is running.
  @Published var queue = [String]() {
    didSet {
      // The next one that comes in starts by itself again.
      if queue.isEmpty, isQueueHeld { isQueueHeld = false }
    }
  }
  /// The one before them failed or was stopped, so the person says whether they still should run.
  @Published var isQueueHeld = false { didSet { if !isQueueHeld { questions.close(.next) } } }
  /// Sets up, ends or reports what Swoop keeps doing. Only the person's own words get there.
  var onStanding: ((Standing.Wish) -> String?)?
  /// What Swoop was in the middle of when it closed, until the person says what to do with it.
  @Published var offered: Unfinished? { didSet { if offered == nil { questions.close(.before) } } }
  /// It opened again in the middle of that and goes on with it in a moment.
  var resuming = false
  /// What Swoop asked, so that “go on”, “no” and “forget it” are about the right thing.
  @Published var questions = Questions()
  /// When it asked last.
  var askedAt = -1000.0
  /// This request went on after a restart, and something in it can't be taken back.
  var isRepeat = false
  /// A step of it sent, deleted or bought something. And the one that is doing that right now.
  var weighty = false
  var risky: String?
  var began = Date()
  /// The brain has to hear that Swoop was closed in the middle.
  var resumes = false
  /// Something happened that has to be on the disk before Swoop could close.
  var onBookmark: () -> Void = {}
  private var isOwn: Bool { visit == nil && works && !(pursuit?.words ?? goal).isEmpty && !live && !share }
  /// It has a password or a code in it, so nothing of it is ever written down or kept.
  var isPrivate: Bool { isOwn && (sealed || !Unfinished.mayKeep(pursuit?.words ?? goal)) }
  /// What is running, so that it can go on after a restart.
  var unfinished: Unfinished? {
    let asked = pursuit?.words ?? goal
    // What comes after one with a password in it may need it, so that waits for a word.
    let runs = isOwn && !isPrivate && !Unfinished.endsItself(asked)
    guard runs || !queue.isEmpty else { return nil }
    var all = Unfinished(runs ? asked : "", done: runs ? completed : [], next: queue.filter(Unfinished.mayKeep), began: began, saved: Date())
    // One that is only being counted down has not gone out yet.
    if runs { (all.isChat, all.risky, all.isWeighty, all.sent, all.isEarly) = (chatting, risky, weighty, weighty ? sentOnRequest : 0, early == nil ? nil : true) }
    if runs && isHeld || (isQueueHeld || isPrivate) && !queue.isEmpty { all.isHeld = true }
    return all
  }
  /// The request ended before it was done. Nothing stays paused, and what comes next may have needed this one,
  /// so it waits for a word. Adds that to the message.
  func letGo(_ message: String) -> String {
    (isHeld, theirs) = (false, nil)
    return andNext(message)
  }
  let polisher = Polisher()
  /// The other app whose request Swoop is working on, or nil while it works for the person.
  var visit: Visit?
  /// Who the last request came from, also once it is over. Empty for the person.
  var asker = ""
  /// That request is over, and what came of it.
  var onLeave: ((Visit, Report) -> Void)?
  var earlier: Earlier?
  /// The last request that failed, and the rewording that then worked.
  var missed: Earlier?
  var offer: Earlier?
  var lastSimple: SwoopAction?
  var finding: Finding?
  // Always-on listening. Work is done in the order it was said.
  var hearing: Task<Void, Never>?
  var pumping: Task<Void, Never>?
  var work = [Heard]()
  var earlyFailed = false
  /// The first step of a sentence was dropped before it ran, so the rest can't count on it.
  var earlyLost = false
  @Published var heard = ""
  /// Messages this request already sent on the user's own “… and send it”.
  var sentOnRequest = 0
  /// The other steps their words covered: deletes, purchases, installs and so on.
  var didOnRequest = [Asked.Done]()
  /// The request a timer or a watched window started by itself.
  var early: String?
  @Published var typist: Typist? {
    didSet {
      guard typist !== oldValue else { return }
      draft = Draft()
      quietly?.cancel()
    }
  }
  /// Words for that box that aren't in it yet, and the wait for the end of the thought.
  var draft = Draft()
  var quietly: Task<Void, Never>?
  let editor = Polisher()
  /// Typing ended by itself, so later words are requests again.
  var lostBox = false
  /// A step before the text failed while the user was still talking, and the brain may know better.
  var rescue = false
  /// The last whole utterance.
  var lastSaid = ""
  /// Give the keyboard back to the app in front.
  var onYield: (() -> Void)?
  /// Added to the result of a corrected request.
  var learned = ""
  /// Feedback for later that nothing has saved yet.
  var untold: String?
  /// When nobody answered a question about a password in time.
  var unanswered: Double?
  /// Characters read from the last picture Swoop took itself. For the live check.
  var lastSeen = 0
  init(
    preferences: UserDefaults = .standard,
    runStep: @escaping Executor = { request, approved in
      try await Desktop.execute(request, approved: approved)
    }
  ) {
    self.preferences = preferences
    notebook = Notebook(preferences)
    mind = Mind(preferences, learned: notebook.url)
    coach = TypingCoach(mind: mind, preferences: preferences)
    // A copy that only runs checks leaves the real timers alone.
    let regular = preferences === UserDefaults.standard && CommandLine.arguments.dropFirst().allSatisfy { $0 == "--setup" }
    var later = regular ? Worker.root.appendingPathComponent("later.json") : nil
    #if LAB
      if Lab.isOn { later = Lab.folder.appendingPathComponent("later.json") }
    #endif
    waiting = Waiting(later)
    records = Records(regular ? Worker.root.appendingPathComponent("journal.json") : nil, preferences: preferences)
    var voiceFile = regular ? Worker.root.appendingPathComponent("voice.json") : nil
    #if LAB
      if Lab.isOn { voiceFile = Lab.folder.appendingPathComponent("voice.json") }
    #endif
    known = KnownVoice(voiceFile, preferences: preferences)
    layouts = LayoutStore(
      preferences === UserDefaults.standard
        ? Worker.root.appendingPathComponent("layouts.json") : nil)
    self.runStep = runStep
    usePlans()
    // A long drag stops when the person takes the mouse, if Swoop steps aside for them at all.
    Desktop.tookOver = { [weak self] since in
      guard let self, self.yields, self.driver.isOn else { return false }
      return self.driver.idle < ProcessInfo.processInfo.systemUptime - since
    }
  }
  @Published var mode = Mode.auto
  @Published var prompt = ""
  @Published var result = ""
  /// The result is a reply to read, not a short action report.
  var answered = false
  @Published var status = "Ready on this Mac"
  @Published var busy = false { didSet { stayAwake() } }
  private var awake: NSObjectProtocol?
  /// A dark screen would end the request, so it stays on while one runs. Not while that one is paused.
  private func stayAwake() {
    let runs = busy && !isHeld
    if runs, awake == nil {
      awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Working on a request")
    } else if !runs, let old = awake {
      ProcessInfo.processInfo.endActivity(old)
      awake = nil
    }
  }
  @Published var recording = false
  @Published var speaking = false
  @Published var proposal: Proposal? {
    // “This waits for your yes” isn't true any more.
    didSet { if oldValue != nil, proposal == nil { dropReply() } }
  }
  @Published var target: Target?
  /// Pictures pasted in the bar that wait for the request.
  @Published var pasted = [PastedImage]()
  /// Pictures of this request that Claude hasn't seen yet, and the ones being talked about.
  var unsent = [PastedImage]()
  var about = [PastedImage]()
  var aboutSince = -1000.0
  /// This request came with a picture, and not the one before it.
  var broughtImages = false
  @Published var share = false
  @Published var mic = false
  @Published var screen = false
  @Published var access = false
  @Published var input = false
  @Published var fullDisk = false
  @Published var lastActions = [String]()
  @Published var failed = false
  let model = LocalEngine.worker, voice = Worker(.voice)
  let microphone = Microphone()
  var player: AVAudioPlayer?
  /// Tells a call that is going on.
  var onLoudness: ((Double) -> Void)?
  var job: Task<Void, Never>?
  var watchdog: Task<Void, Never>?
  var run = UUID()
  var completed = [String]()
  var sequence = [Intent]()
  var goal = ""
  var recentQA = ""
  var expectedPID: pid_t?
  var expectedWindow: AXUIElement?
  var expiry: Task<Void, Never>?
  var utterance = UUID()
  @Published var live = false
  var watchID: UUID?
  var watchTask: Task<Void, Never>?
  var latest: ScreenImage?
  /// The screen as it was while the user finished asking.
  var peeked: (words: String, view: ViewState?, time: Double)?
  var peeking: Task<Void, Never>?
  /// Apps whose picture was taken since Swoop started, and the one being taken.
  var pictured = Set<String>()
  var picturing: Task<Void, Never>?
  /// The request whose own learned steps are running, and steps that just worked.
  var practiced: String?
  var worked: (said: String, did: [Lessons.Did], front: String?, page: URL?)?
  var pinned: AXUIElement?
  var singleWindow: AXUIElement?
  var usingImage = false
  var cacheExpiry: Task<Void, Never>?
  var preheat: Task<Void, Never>?
  var isOpen = false
  var autoApprove: Bool {
    get { FullAccess.isOn || preferences.bool(forKey: "autoApproveSupported") }
    set {
      preferences.set(newValue, forKey: "autoApproveSupported")
      // Full access is the one switch that decides. Who wants to be asked again doesn't have it any more.
      if !newValue, reach.contains(.freely) { reach.remove(.freely) }
    }
  }
  /// What the user turned on under Access. Claude is told on its next start.
  var reach: Access {
    get { Access(rawValue: preferences.integer(forKey: "access")) }
    set {
      preferences.set(newValue.rawValue, forKey: "access")
      Access.use(newValue)
      // In the middle of a request that would break it off. Its helper starts again once it is over.
      guard pursuit == nil else { return brain.outdate() }
      brain.cancel()
      if canThink { brain.warm() }
    }
  }
  /// Take a picture of the front window when a request needs one. Kept in memory only.
  var looks: Bool {
    get { !preferences.bool(forKey: "neverLook") }
    set { preferences.set(!newValue, forKey: "neverLook") }
  }
  var quick: Bool {
    get { !preferences.bool(forKey: "reviewAll") }
    set { preferences.set(!newValue, forKey: "reviewAll") }
  }
  var keepWarm: Bool {
    get { !preferences.bool(forKey: "coldModels") }
    set { preferences.set(!newValue, forKey: "coldModels") }
  }
  var streaming: Bool {
    get { !preferences.bool(forKey: "waitForVoice") }
    set { preferences.set(!newValue, forKey: "waitForVoice") }
  }

  func refreshPermissions() {
    access = AXIsProcessTrusted()
    screen = CGPreflightScreenCaptureAccess()
    input = CGPreflightListenEventAccess()
    fullDisk = Self.canReadProtectedFiles()
    mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
  }
  /// macOS has no Full Disk Access query, but only that access can open these.
  /// They are closed straight away and nothing is read.
  private static func canReadProtectedFiles() -> Bool {
    [
      "/Library/Application Support/com.apple.TCC/TCC.db", NSHomeDirectory() + "/Library/Safari",
      NSHomeDirectory() + "/Library/Messages",
    ].contains { path in
      let file = open(path, O_RDONLY)
      guard file >= 0 else { return false }
      close(file)
      return true
    }
  }
  func refresh() {
    refreshPermissions()
    if let front = Target(NSWorkspace.shared.frontmostApplication) {
      if target?.pid != front.pid { stopSharing() }
      target = front
      // Words said while another app was in front go in once the user is back.
      if typist?.waiting == true, front.pid == typist?.target.pid { take([.text("")]) }
    }
  }
  func requestMic() {
    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
      AVCaptureDevice.requestAccess(for: .audio) { _ in
        Task { @MainActor in
          self.refresh()
          if self.mic && self.failed && self.status == "Allow Microphone access" {
            self.failed = false
            self.status = "Ready on this Mac"
          }
        }
      }
    } else {
      privacy("Microphone")
    }
  }
  func privacy(_ pane: String) {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)
    {
      NSWorkspace.shared.open(url)
    }
  }
  func requestScreen() {
    if !CGRequestScreenCaptureAccess() { privacy("ScreenCapture") }
    refresh()
  }
  func requestAccess() {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    if !AXIsProcessTrustedWithOptions([key: true] as CFDictionary) { privacy("Accessibility") }
    refresh()
  }
  /// This ends the request.
  func stop(_ message: String = "Stopped", preserveCache: Bool = false) {
    dropReply()
    let ran = works, during = risky
    let chat = pursuit?.chat?.log.tail(1500, apart: "\n\n", tidy: true) ?? ""
    closeReply(chat.isEmpty ? during.map(Self.stopped) ?? "You stopped it." : chat)
    if busy { unlearn() }
    leave(stopped: true)
    questions.moveOn()
    stops += 1
    counting = false
    run = UUID()
    utterance = UUID()
    job?.cancel()
    watchdog?.cancel()
    expiry?.cancel()
    stopSharing()
    microphone.stop()
    recording = false
    settling = false
    work = []
    typist = nil
    lostBox = false
    rescue = false
    openBox = false
    earlyFailed = false
    finding = nil
    endPursuit()
    heard = ""
    if !preserveCache || busy || !keepWarm { unloadModels() }
    player?.stop()
    player = nil
    job = nil
    watchdog = nil
    speaking = false
    busy = false
    proposal = nil
    sequence = []
    completed = []
    expectedPID = nil
    expectedWindow = nil
    goal = ""
    if message.hasPrefix("Ready") {
      // The box closes, so nobody would read a question.
      (isHeld, theirs) = (false, nil)
      if !queue.isEmpty { isQueueHeld = true }
      status = message
    } else {
      status = letGo(chat.isEmpty ? message : "Stopped the chat")
      offered?.isHeld = true
    }
    failed = false
    usingImage = false
    Desktop.clear()
    if !message.hasPrefix("Ready") { showStop(chat, ran: ran, during: during) }
  }
  func clear() {
    isOpen = false
    // Closing the box between two requests ends nothing, so the next one still comes.
    let holds = isQueueHeld || works
    stop("Ready on this Mac", preserveCache: true)
    isQueueHeld = holds && !queue.isEmpty
    result = ""
    answered = false
    lasting = false
    sawNews()
    question = ""
    rested = nil
    learned = ""
    prompt = ""
    missed = nil
    offer = nil
    lastProject = nil
    lastTyped = nil
    scene = nil
    notice = ""
    recentQA = ""
    lastActions = []
    dropImages()
    target = nil
    Desktop.previous = nil
    expireCache()
  }
  func begin(_ message: String, timeout: Double = 150) -> UUID {
    run = UUID()
    let id = run
    busy = true
    failed = false
    status = message
    player?.stop()
    speaking = false
    watchdog?.cancel()
    cacheExpiry?.cancel()
    allow(timeout, id)
    return id
  }
  /// Stop by itself when nothing moves for this long. A long task asks for more time at each step.
  func allow(_ seconds: Double = 150, _ id: UUID) {
    watchdog?.cancel()
    watchdog = Task {
      try? await Task.sleep(for: .seconds(seconds))
      // Time in which it was told to wait doesn't count.
      while !Task.isCancelled, self.run == id, self.isHeld {
        try? await Task.sleep(for: .seconds(2))
        // The request sees a moment later that it may go on, and asks for more time then.
        if !self.isHeld { try? await Task.sleep(for: .seconds(1)) }
      }
      if !Task.isCancelled, self.busy, self.run == id {
        let problem = "That got stuck, so I stopped. " + (self.risky.map { "Check whether this happened: " + $0 + "." } ?? "Try it another way.")
        self.closeReply(problem, failed: true)
        self.leave(problem)
        self.stop(problem)
        self.failed = true
      }
    }
  }
  func end(_ message: String) {
    status = message
    busy = false
    usingImage = false
    lastDone = ProcessInfo.processInfo.systemUptime
    watchdog?.cancel()
    noteReply()
    expireCache()
    if proposal == nil {
      isHeld = false
      leave()
      giveBack()
    }
  }
  /// Puts the app the person went to during the request in front again, unless the request was about opening something.
  private func giveBack() {
    guard let pid = theirs else { return }
    theirs = nil
    guard completed.last?.hasPrefix("Open") != true else { return }
    Task { await Desktop.front(pid) }
  }
  func check(_ id: UUID) throws {
    guard id == run, !Task.isCancelled else { throw CancellationError() }
  }
  func fail(_ error: Error, _ id: UUID) {
    guard id == run else { return }
    #if LAB
      Lab.sent.append("failed: " + error.localizedDescription)
    #endif
    finding = nil
    unlearn()
    endPursuit()
    openBox = false
    proposal = nil
    sequence = []
    expectedWindow = nil
    expiry?.cancel()
    speaking = false
    failed = true
    if usingImage {
      result = ""
      stopSharing()
    }
    Desktop.clear()
    earlier?.outcome = "Failed: " + error.localizedDescription
    if visit == nil, (error as? Problem)?.gap == true || error is RoutingError, let earlier,
      !earlier.text.isEmpty
    {
      missed = Earlier(text: earlier.text)
      notebook.missed(earlier.text, error.localizedDescription)
    }
    end(error.localizedDescription)
    // Only now, since another app that asked for this gets the error, and what is in line is none of its business.
    status = andNext(status)
    // A reply they just got doesn't cover why it failed.
    if asideIsReply, !aside.isEmpty { besides = status + "\n\n" + besides }
  }

  func speak() {
    if speaking {
      voice.cancel()
      player?.stop()
      speaking = false
      return
    }
    guard !result.isEmpty, !busy, !recording, proposal == nil else { return }
    let id = begin("Preparing Kokoro…")
    let words = Asks.report(result), excerpt = String(words.prefix(360))
    job = Task {
      do {
        let reply = try await voice.call(Request(op: "speak", text: excerpt))
        try check(id)
        guard let data = reply.audio else { throw Problem("No audio returned.") }
        let audio = try AVAudioPlayer(data: data)
        audio.volume = Float(loudness)
        player = audio
        guard audio.play() else { throw Problem("No playback device.") }
        speaking = true
        end(words.count > 360 ? "Reading the first 360 characters" : "Speaking locally")
        while audio.isPlaying, !Task.isCancelled { try await Task.sleep(for: .milliseconds(100)) }
        if run == id {
          speaking = false
          status = "Ready on this Mac"
        }
      } catch { self.fail(error, id) }
    }
  }
  func diagnose() {
    guard !busy, proposal == nil else { return }
    result = ""
    let id = begin("Checking local models…", timeout: 240)
    job = Task {
      do {
        try await Diagnostics.run(model: model, voice: voice) { msg in
          if id == self.run {
            self.status = msg
            if !msg.hasSuffix("…") { self.result += msg + "\n" }
          }
        }
        try check(id)
        end("Passed · models only, no microphone or screen access used")
      } catch { self.fail(error, id) }
    }
  }
}
