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
  private let preferences: UserDefaults
  let notebook: Notebook
  var earlier: Earlier?
  /// Added to the result of a corrected request.
  var learned = ""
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
  @Published var share = false
  @Published var mic = false
  @Published var screen = false
  @Published var access = false
  @Published var input = false
  @Published var fullDisk = false
  @Published var lastActions = [String]()
  @Published var failed = false
  let model = Worker(.model), voice = Worker(.voice)
  private let microphone = Microphone()
  private var player: AVAudioPlayer?
  var job: Task<Void, Never>?
  private var watchdog: Task<Void, Never>?
  private var run = UUID()
  var completed = [String]()
  var sequence = [Intent]()
  var goal = ""
  var recentQA = ""
  var expectedPID: pid_t?
  var expectedWindow: AXUIElement?
  var expiry: Task<Void, Never>?
  private var utterance = UUID()
  @Published var live = false
  var watchID: UUID?
  var watchTask: Task<Void, Never>?
  var latest: ScreenImage?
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
      if target?.pid != front.pid {
        stopSharing()
        if recording { stop("Front app changed.") }
      }
      target = front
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
  func stop(_ message: String = "Stopped", preserveCache: Bool = false) {
    run = UUID()
    utterance = UUID()
    job?.cancel()
    watchdog?.cancel()
    expiry?.cancel()
    stopSharing()
    microphone.stop()
    if !preserveCache || busy || !keepWarm { unloadModels() }
    player?.stop()
    player = nil
    job = nil
    watchdog = nil
    recording = false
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
  }
  func clear() {
    isOpen = false
    stop("Ready on this Mac", preserveCache: true)
    result = ""
    answered = false
    learned = ""
    prompt = ""
    recentQA = ""
    lastActions = []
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
    watchdog = Task {
      try? await Task.sleep(for: .seconds(timeout))
      if !Task.isCancelled, self.busy, self.run == id {
        self.stop("Timed out. Try a shorter request.")
        self.failed = true
      }
    }
    return id
  }
  func end(_ message: String) {
    status = message
    busy = false
    usingImage = false
    watchdog?.cancel()
    expireCache()
  }
  func check(_ id: UUID) throws {
    guard id == run, !Task.isCancelled else { throw CancellationError() }
  }
  func fail(_ error: Error, _ id: UUID) {
    guard id == run else { return }
    microphone.stop()
    if recording { voice.cancel() }
    recording = false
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
    end(error.localizedDescription)
  }

  func listen() {
    guard !busy, proposal == nil else { return }
    refresh()
    guard mic else {
      failed = true
      status = "Allow Microphone access"
      requestMic()
      return
    }
    let token = begin("Listening…")
    let original = target
    expectedPID = original?.pid
    expectedWindow = nil
    let canStream = streaming && (quick || autoApprove) && [.auto, .assist, .steps].contains(mode)
    do {
      let stream = try microphone.start()
      utterance = UUID()
      let current = utterance
      recording = true
      prompt = ""
      result = ""
      completed = []
      sequence = []
      let automaticEnd = streaming
      Task {
        try? await Task.sleep(for: .seconds(30))
        if self.utterance == current, self.recording { self.release() }
      }
      job = Task {
        do {
          var gate = StreamingGate()
          var seconds: Double = 0
          _ = try await voice.call(Request(op: "begin"))
          try check(token)
          for await chunk in stream {
            try check(token)
            let part = try await voice.call(
              Request(op: "chunk", samples: chunk.data, rate: chunk.rate))
            try check(token)
            seconds += Double(chunk.data.count / 4) / chunk.rate
            prompt = part.text ?? ""
            if Rules.isStop(prompt) && part.ended == true {
              stop()
              return
            }
            if recording, canStream, let original, original.eligible, access,
              let action = gate.observe(prompt, at: seconds)
            {
              let state = try await snapshot(original, false)
              try check(token)
              let move = Proposal(action: action, state: state, title: action.summary, quick: true)
              guard move.decision == .quick, original.pid == target?.pid else {
                throw Problem("The voice target changed.")
              }
              let outcome = try await runStep(move, false)
              try check(token)
              remember(move, outcome)
              expectedWindow = state.window
            }
            if automaticEnd, part.ended == true, !prompt.isEmpty, recording { release() }
          }
          try check(token)
          let decoded = try await voice.call(Request(op: "finish"))
          try check(token)
          prompt = decoded.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
          if prompt.isEmpty {
            end("No speech detected")
            return
          }
          guard original?.pid == target?.pid else {
            throw Problem("The front app changed. Ask again.")
          }
          end("Transcribed on this Mac")
          submit(gate, spoken: true)
        } catch {
          if token == run { voice.cancel() }
          fail(error, token)
        }
      }
    } catch { fail(error, token) }
  }
  func release() {
    guard recording else { return }
    microphone.stop()
    recording = false
    status = "Finishing transcription…"
  }
  func speak() {
    if speaking {
      voice.cancel()
      player?.stop()
      speaking = false
      return
    }
    guard !result.isEmpty, !busy, proposal == nil else { return }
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
