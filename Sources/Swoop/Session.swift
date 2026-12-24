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
  /// The last dictation was left out because it sounded like someone else. If it was the person
  /// after all, this is what to learn from.
  var refused: (samples: [OwnVoice.Sample], place: String)?
  /// Requests since Swoop started, oldest first, for the up arrow.
  private(set) var asked = [String]()
  func keep(_ text: String) {
    guard Lessons.savable(text) || text.split(separator: " ").count < 3 && !text.contains(where: \.isNumber) else { return }
    asked.removeAll { $0 == text }
    asked = Array((asked + [text]).suffix(40))
  }
  func forget() { asked = [] }
  /// Something the user was waiting for, shown like an answer.
  func announce(_ text: String) {
    failed = false
    lasting = true
    prompt = ""
    completed = []
    result = text
    answered = true
    status = "Done"
    #if LAB
      Lab.sent.append("news: " + text)
    #endif
  }
  let brain = Brain()
  let driver = Driver()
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
  var recent = [String]()
  /// The mic picked up words that weren't meant for Swoop.
  var overheard = false
  /// Looks at words from a phone before anything else does, with whether they are complete. True
  /// means they are taken care of.
  var onFar: ((String, Bool) -> Bool)?
  /// The user said to stop listening.
  var onSleep: (() -> Void)?
  /// What was showing before the current request.
  var showed = (result: "", answered: false)
  var lastProject: String?
  /// What was typed last, for “send it”.
  var lastTyped: (pid: pid_t, text: String)?
  /// A box was found for the user, so their next words are text.
  var openBox = false
  /// Why the brain couldn't help, said once.
  var notice = ""
  /// The last answer came from the brain, so it may be mentioned to it again.
  var shareable = false
  /// This request typed a password, so its words are dropped at the end.
  var sealed = false
  /// The last request in the history still waits for what came of it.
  var replying = false
  var lastDone = -100.0
  // Dictation with Fn.
  @Published var flow: FlowState?
  var flowJob: Task<Void, Never>?
  /// How high the wave goes, from 0 to 1. It only moves for the person's own voice.
  var flowLevel: Float = 0
  /// Dictations the user threw away while they were running.
  var flowDropped = Set<UUID>()
  /// The mic was on for commands when Fn was pressed.
  var flowResumes = false
  /// Show a page of Swoop's own window.
  var onHub: ((Hub) -> Void)?
  /// Change one of Swoop's own switches, or how much it does without asking. Says what happened.
  var onSetting: ((OwnSetting, Bool) -> String?)?
  var onReach: ((OwnReach) -> String?)?
  /// An alarm or news the person was waiting for. It stays until they saw it.
  var lasting = false
  /// The request the result belongs to.
  var question = ""
  /// When the box went away by itself.
  var rested: Double?
  /// The mic was turned on to stay on, whatever the setting says.
  var keeps = false
  /// The last dictated text, until Swoop quits.
  var lastFlow = ""
  let polisher = Polisher()
  /// Dictation began or ended.
  var onFlow: ((Bool) -> Void)?
  /// Something about dictation needs saying, so the bar has to be on screen.
  var onExplain: (() -> Void)?
  /// Puts dictated text in Swoop's own bar when the user is typing there.
  var onDictated: ((String) -> Bool)?
  /// Something said with Fn and Control that is a request, not an edit.
  var onRequest: ((String) -> Void)?
  var flowScene: Task<FlowScene, Never>?
  var flowWatch: Task<Void, Never>?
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
  @Published var heard = ""
  /// Messages this request already sent on the user's own “… and send it”.
  var sentOnRequest = 0
  /// The other steps their words covered: deletes, purchases, installs and so on.
  var didOnRequest = [Asked.Done]()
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
    waiting = Waiting(regular ? Worker.root.appendingPathComponent("later.json") : nil)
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
  }
  @Published var mode = Mode.auto
  @Published var prompt = ""
  @Published var result = ""
  /// The result is a reply to read, not a short action report.
  var answered = false
  @Published var status = "Ready on this Mac"
  @Published var busy = false
  @Published var recording = false
  @Published var speaking = false
  @Published var proposal: Proposal?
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
  let model = Worker(.model), voice = Worker(.voice)
  let microphone = Microphone()
  var player: AVAudioPlayer?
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
    get { preferences.bool(forKey: "autoApproveSupported") }
    set { preferences.set(newValue, forKey: "autoApproveSupported") }
  }
  /// What the user turned on under Access. Claude is told on its next start.
  var reach: Access {
    get { Access(rawValue: preferences.integer(forKey: "access")) }
    set {
      preferences.set(newValue.rawValue, forKey: "access")
      Access.use(newValue)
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
  /// `dictating` leaves the dictation alone that has just begun.
  func stop(_ message: String = "Stopped", preserveCache: Bool = false, dictating: Bool = false) {
    flowResumes = false
    if !dictating { cancelFlow() }
    let chat = pursuit?.chat?.log.tail(1500, apart: "\n\n", tidy: true) ?? ""
    closeReply(chat.isEmpty ? "You stopped it." : chat)
    if busy { unlearn() }
    stops += 1
    counting = false
    run = UUID()
    utterance = UUID()
    job?.cancel()
    watchdog?.cancel()
    expiry?.cancel()
    stopSharing()
    if !dictating { microphone.stop() }
    recording = false
    work = []
    typist = nil
    lostBox = false
    rescue = false
    openBox = false
    earlyFailed = false
    finding = nil
    endPursuit()
    heard = ""
    if !dictating, !preserveCache || busy || !keepWarm { unloadModels() }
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
    status = message
    failed = false
    usingImage = false
    Desktop.clear()
    if !chat.isEmpty {
      // Leave what was said on screen.
      status = "Stopped the chat"
      result = chat
      answered = true
    }
  }
  func clear(dictating: Bool = false) {
    isOpen = false
    stop("Ready on this Mac", preserveCache: true, dictating: dictating)
    result = ""
    answered = false
    lasting = false
    question = ""
    rested = nil
    learned = ""
    prompt = ""
    missed = nil
    offer = nil
    recent = []
    lastProject = nil
    lastTyped = nil
    scene = nil
    notice = ""
    recentQA = ""
    lastActions = []
    dropImages()
    target = nil
    Desktop.previous = nil
    if !dictating { expireCache() }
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
      if !Task.isCancelled, self.busy, self.run == id {
        let problem = "That got stuck, so I stopped. Try it another way."
        self.closeReply(problem, failed: true)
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
    if (error as? Problem)?.gap == true || error is RoutingError, let earlier,
      !earlier.text.isEmpty
    {
      missed = Earlier(text: earlier.text)
      notebook.missed(earlier.text, error.localizedDescription)
    }
    end(error.localizedDescription)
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
    let excerpt = String(result.prefix(360))
    job = Task {
      do {
        let reply = try await voice.call(Request(op: "speak", text: excerpt))
        try check(id)
        guard let data = reply.audio else { throw Problem("No audio returned.") }
        let audio = try AVAudioPlayer(data: data)
        player = audio
        guard audio.play() else { throw Problem("No playback device.") }
        speaking = true
        end(result.count > 360 ? "Reading the first 360 characters" : "Speaking locally")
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
