import AVFoundation
import Observation
import UIKit

/// One thing that was asked, and what came of it.
struct Turn: Identifiable, Equatable {
  let id = UUID()
  var request: String
  var answer = ""
  var status = ""
  var isBusy = false
  var hasFailed = false
}

/// The paired Mac: the connection, the call and what Swoop is doing there.
@MainActor
@Observable
final class Mac {
  static let shared = Mac()
  /// How the Mac knows this iPhone or iPad.
  private static let device = Device(id: UIDevice.current.identifierForVendor?.uuidString ?? "", name: UIDevice.current.name)
  enum Phase: Equatable { case unpaired, looking, connected, trouble(String) }
  enum Call: Equatable { case none, connecting, live(since: Date) }

  private(set) var phase = Phase.unpaired
  private(set) var name = ""
  // What Swoop is doing, piece by piece, so a view only follows what it shows.
  private(set) var heard = ""
  private(set) var question: Question?
  private(set) var isBusy = false
  private(set) var isListening = false
  private(set) var isLocked = false
  @ObservationIgnored private var state = MacState()
  @ObservationIgnored private var isFirst = true
  private(set) var turns = [Turn]()
  private(set) var call = Call.none
  private(set) var isMuted = false
  private(set) var displays = [Welcome.Display]()
  /// Said once, at the top, and gone when it is tapped.
  var notice: String?
  /// The password card, while it is open.
  private(set) var password: PasswordEntry?
  /// Swoop on the Mac is new enough for it.
  private(set) var takesPasswords = false
  let screen = ScreenFeed()

  var speaksAnswers = UserDefaults.standard.object(forKey: "aloud") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(speaksAnswers, forKey: "aloud")
      wire?.send(.aloud(speaksAnswers))
    }
  }
  /// The bar on a call with what is being said.
  var showsWords = UserDefaults.standard.object(forKey: "showsWords") as? Bool ?? true {
    didSet { UserDefaults.standard.set(showsWords, forKey: "showsWords") }
  }
  /// Show the screen as soon as the app opens.
  var opensScreen = UserDefaults.standard.bool(forKey: "opensScreen") {
    didSet { UserDefaults.standard.set(opensScreen, forKey: "opensScreen") }
  }
  var display: UInt32? {
    didSet { if display != oldValue, screen.phase != .off { showScreen() } }
  }

  @ObservationIgnored private var pairing: Pairing?
  /// The pairing came from a code and isn’t kept yet.
  @ObservationIgnored private var isCode = false
  @ObservationIgnored private var wire: Wire?
  @ObservationIgnored private var link: Task<Void, Never>?
  @ObservationIgnored private let phone = Phone()
  @ObservationIgnored private var audio: CallAudio?
  @ObservationIgnored private var patience: Task<Void, Never>?
  @ObservationIgnored private var isActive = false
  @ObservationIgnored private var hadScreen = false
  @ObservationIgnored private var hasOpenedScreen = false

  private init() {
    pairing = Keychain.load()
    name = pairing?.mac ?? ""
    if pairing != nil { phase = .looking }
    screen.onNotice = { [weak self] in self?.notice = $0 }
    phone.onAudio = { [weak self] on in self?.sound(on) }
    phone.onMute = { [weak self] on in
      self?.isMuted = on
      self?.audio?.isMuted = on
    }
    phone.onEnd = { [weak self] in self?.hungUp() }
  }

  var isConnected: Bool { phase == .connected }
  var isCalling: Bool { call != .none }
  var loudness: Double { isMuted ? 0 : audio?.loudness ?? 0 }

  // MARK: Pairing

  /// Reads a code from a link or pasted text.
  func pair(_ text: String) {
    guard let new = Pairing(link: text) else {
      notice = String(localized: "That isn’t a code from Swoop on your Mac.")
      return
    }
    notice = nil
    hangUp()
    screen.stop()
    (pairing, name, isCode) = (new, new.mac, true)
    connect()
  }
  private static let badCode = String(localized: "That code was used already or is too old. Click Pair on your Mac for a new one.")
  /// The code was no good. Back to what worked before, if anything did.
  private func dropCode() {
    isCode = false
    pairing = Keychain.load()
    name = pairing?.mac ?? ""
    notice = Self.badCode
    phase = .unpaired
    link = nil
    if pairing != nil { connect() }
  }
  func forget() {
    hangUp()
    screen.stop()
    // Before anything closes the connection, so the Mac forgets this device too.
    wire?.send(.unpair)
    wire?.close(after: true)
    wire = nil
    link?.cancel()
    link = nil
    Keychain.save(nil)
    (pairing, name, turns, phase, displays) = (nil, "", [], .unpaired, [])
    show(MacState())
  }

  // MARK: The connection

  /// The app came to the front, or went away.
  func isOnScreen(_ on: Bool) {
    guard on != isActive else { return }
    isActive = on
    if on {
      // A new connection brings the screen back once it is there.
      if link == nil { connect() } else if isConnected { bringScreenBack() }
    } else {
      // Nobody can see it, so the Mac doesn't have to send it.
      hadScreen = hadScreen || screen.phase == .live || screen.phase == .starting
      screen.stop()
      if !isCalling { disconnect() }
    }
  }
  private func bringScreenBack() {
    if hadScreen, screen.phase == .off { showScreen() }
    hadScreen = false
  }
  private func disconnect() {
    link?.cancel()
    link = nil
    wire?.close()
    wire = nil
    password = nil
    if pairing != nil { phase = .looking }
  }
  func connect() {
    guard pairing != nil else { return }
    link?.cancel()
    wire?.close()
    wire = nil
    phase = .looking
    link = Task { [weak self] in
      var tries = 0
      while !Task.isCancelled, let pairing = self?.pairing {
        let start = ContinuousClock.now
        do {
          let (wire, welcome) = try await Wire.connect(pairing, .talk, as: Self.device)
          tries = 0
          try await self?.talk(wire, welcome, with: pairing)
        } catch {
          guard !Task.isCancelled, let self else { return }
          self.wire = nil
          self.password = nil
          self.isListening = false
          if self.isCode, (error as? Wire.Failure)?.isRefusal == true { return self.dropCode() }
          tries += 1
          if self.isCalling, self.patience == nil { self.wait(30) }
          // One lost connection isn't worth a message yet.
          let isSure = tries > 1 || .now - start > .seconds(5) || (error as? Wire.Failure)?.isRefusal ?? true
          self.phase = isSure ? .trouble(error.localizedDescription) : .looking
          try? await Task.sleep(for: .seconds(min(5, Double(tries))))
        }
      }
    }
  }
  private func talk(_ wire: Wire, _ welcome: Welcome, with used: Pairing) async throws {
    guard welcome.version == Link.version else { throw Trouble(String(localized: "Update Swoop on your Mac and on this device.")) }
    // After a code, the real secret. Otherwise the same one, with the Mac's newest addresses.
    var kept = welcome.renewed ?? used
    (kept.mac, kept.hosts, kept.port) = (welcome.mac, welcome.hosts, welcome.port)
    if kept != used || welcome.renewed != nil {
      guard Keychain.save(kept) else { throw Trouble(String(localized: "This device couldn’t save the pairing.")) }
      pairing = kept
    }
    isCode = false
    if welcome.renewed != nil { wire.send(.kept) }
    self.wire = wire
    isFirst = turns.isEmpty
    (name, displays, takesPasswords) = (welcome.mac, welcome.displays, welcome.takesPasswords == true)
    phase = .connected
    if notice != Self.badCode { notice = nil }
    if case .live = call { stopWaiting() }
    wire.send(.aloud(speaksAnswers))
    if case .none = call {} else { wire.send(.call(true)) }
    if isActive {
      hadScreen = hadScreen || (opensScreen && !hasOpenedScreen)
      hasOpenedScreen = true
      bringScreenBack()
    }
    try await withTaskCancellationHandler {
      for try await packet in wire.packets { receive(packet) }
    } onCancel: {
      wire.close()
    }
    throw Wire.Failure.closed
  }
  private func receive(_ packet: Packet) {
    if let sound = Sound.speech(packet) {
      if isCalling { audio?.play(sound.pcm, rate: sound.rate) }
      return
    }
    switch packet.fromMac {
    case .state(let new): show(new)
    case .hush: audio?.hush()
    case .ended(let why):
      if !why.isEmpty { notice = why }
      phone.dropped(.remoteEnded)
    // Presses go with the picture.
    case .unpressed: break
    case .trouble(let text): notice = text
    case .passwordBox(let box):
      notice = nil
      password = PasswordEntry(box)
    case .passwordSaid(let id, let edits):
      guard let entry = password, entry.box.id == id, !entry.isSending else { break }
      for edit in edits where entry.draft.apply(edit) { typePassword() }
    case .passwordOver(let id, let why):
      if password?.box.id == id { password = nil }
      if !why.isEmpty { notice = why }
    case .welcome, nil: break
    }
  }
  private func show(_ new: MacState) {
    let old = state
    state = new
    (heard, question, isBusy, isListening, isLocked) = (new.heard, new.question, new.busy, new.listening && isCalling, new.locked)
    if case .connecting = call, new.listening {
      stopWaiting()
      call = .live(since: .now)
      phone.connected()
    }
    // The first news after connecting is about something from before, unless it is still going on.
    let isOld = isFirst && !new.busy && new.question == nil
    isFirst = false
    guard !new.request.isEmpty, !isOld else { return }
    if turns.isEmpty || new.request != old.request || new.busy && !old.busy && !turns.last!.isBusy {
      turns.append(Turn(request: new.request))
      if turns.count > 40 { turns.removeFirst() }
    }
    // The Mac clears its bar after a while. What it said stays here.
    guard var turn = turns.last, turn.isBusy || new.busy || old.question != nil || !new.answer.isEmpty || new.failed else { return }
    (turn.answer, turn.status, turn.isBusy, turn.hasFailed) = (new.answer, new.status, new.busy, new.failed)
    if turn != turns.last { turns[turns.count - 1] = turn }
  }

  // MARK: What the person does

  func say(_ text: String) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    guard let wire else {
      notice = Wire.Failure.unreachable.localizedDescription
      return
    }
    wire.send(.say(text))
  }
  func stop() { wire?.send(.stop) }
  func answer(_ question: Question, _ yes: Bool) { wire?.send(.answer(question.id, yes)) }

  /// Asks the Mac which password box is in front. The card opens when there is one.
  func askPassword() {
    guard let wire else { return notice = Wire.Failure.unreachable.localizedDescription }
    notice = nil
    wire.send(.askPassword)
  }
  /// Sends it once and forgets it here, whatever comes of it.
  func typePassword() {
    guard let wire, let entry = password, !entry.isSending, !entry.draft.text.isEmpty else { return }
    entry.isSending = true
    wire.send(.password(entry.box.id, entry.draft.text))
    entry.draft = PasswordDraft()
  }
  func leavePassword() {
    guard let entry = password else { return }
    wire?.send(.leavePassword(entry.box.id))
    password = nil
  }

  func showScreen() {
    guard let pairing, isConnected else { return }
    screen.start(pairing, as: Self.device, display: display)
  }
  func hideScreen() { screen.stop() }

  // MARK: The call

  func startCall() {
    guard !isCalling, pairing != nil else { return }
    Task {
      guard await AVAudioApplication.requestRecordPermission() else {
        notice = String(localized: "Turn on the microphone for Swoop in Settings to call your Mac.")
        return
      }
      guard !isCalling else { return }
      call = .connecting
      notice = nil
      isMuted = false
      if link == nil { connect() }
      wait(15)
      do {
        try await phone.start(name)
        wire?.send(.call(true))
      } catch {
        notice = error.localizedDescription
        phone.dropped(.failed)
      }
    }
  }
  /// A call without the Mac ends by itself.
  private func wait(_ seconds: Double) {
    stopWaiting()
    patience = Task {
      try? await Task.sleep(for: .seconds(seconds))
      guard !Task.isCancelled else { return }
      if notice == nil { notice = Wire.Failure.unreachable.localizedDescription }
      phone.dropped(call == .connecting ? .unanswered : .failed)
    }
  }
  private func stopWaiting() {
    patience?.cancel()
    patience = nil
  }
  func hangUp() { if isCalling { phone.end() } }
  func toggleMute() { phone.mute(!isMuted) }
  private func sound(_ on: Bool) {
    audio?.stop()
    audio = nil
    guard on, isCalling else { return }
    let audio = CallAudio { [weak self] data in
      Task { @MainActor in self?.wire?.send(Packet(.microphone, data)) }
    }
    audio.isMuted = isMuted
    do {
      try audio.start()
      self.audio = audio
    } catch {
      notice = error.localizedDescription
      phone.dropped(.failed)
    }
  }
  private func hungUp() {
    stopWaiting()
    audio?.stop()
    audio = nil
    guard isCalling else { return }
    call = .none
    isMuted = false
    wire?.send(.call(false))
    if !isActive { disconnect() }
  }
}
