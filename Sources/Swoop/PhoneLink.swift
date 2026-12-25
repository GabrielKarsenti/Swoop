import AppKit
import Combine
import IOKit.pwr_mgt
import Network
import Policy

/// Lets the paired iPhone and iPad talk to Swoop and see this Mac's screen. Nothing listens on the
/// network until one is paired or a code is on screen. Each device has its own secret and its own
/// port, and a connection has to prove it knows the secret before a single message is read.
@MainActor
final class PhoneLink {
  private weak var app: AppDelegate?
  let session: Session
  private let store: PhoneStore
  private let port: UInt16
  /// One for each secret, by the name it is announced with.
  private var doors = [String: NWListener]()
  private(set) var guests = [UUID: Guest]()
  private(set) var devices = [PairedDevice]()
  /// A code on screen that no device has used yet.
  private(set) var offer: (pairing: Pairing, until: Date)?
  private var lapse: Task<Void, Never>?
  private(set) var problem = ""
  /// Something the window or the menu shows has changed.
  var onChange: () -> Void = {}

  // The call. There is one at a time.
  private var callerID: UUID?
  var caller: Guest? { callerID.flatMap { guests[$0] } }
  var calling: Bool { callerID != nil }
  /// The password card on a phone. There is one at a time.
  var card: PasswordCard?
  private let talker = Worker(.speech)
  private var saying: Task<Void, Never>?
  private var said = ""
  /// When the phone will have played everything that was sent.
  private var playing = 0.0
  private var opened = -10.0
  private var awake: NSObjectProtocol?
  private var leaving: Task<Void, Never>?

  private var following: AnyCancellable?
  private var state = MacState()
  private var request = ""
  private var asked: (text: String, id: UUID)?

  init(_ app: AppDelegate, store: PhoneStore, port: UInt16 = Pairing.port) {
    (self.app, session, self.store, self.port) = (app, app.session, store, port)
    session.onFar = { [weak self] text, ended in self?.hears(text, ended) == true }
    session.onSleep = { [weak self] in
      if self?.calling == true { self?.endCall("You told Swoop to stop listening.") }
    }
  }

  // MARK: Pairing

  var allowed: Bool {
    get { !session.preferences.bool(forKey: "phoneOff") }
    set {
      session.preferences.set(!newValue, forKey: "phoneOff")
      if newValue { start() } else { shut() }
      onChange()
    }
  }
  /// The paired devices may press what they see on the screen.
  var presses: Bool {
    get { !session.preferences.bool(forKey: "touchOff") }
    set {
      session.preferences.set(!newValue, forKey: "touchOff")
      onChange()
    }
  }
  private var talks: [Guest] { guests.values.filter { $0.channel == .talk && $0.renewed == nil } }
  var watching: Bool { guests.values.contains { $0.cast != nil } }
  func isConnected(_ id: PairedDevice.ID) -> Bool { talks.contains { $0.pairing.name == id } }

  func start() {
    if devices.isEmpty { devices = store.load() }
    if allowed { devices.forEach { open($0.pairing) } }
    if let offer { open(offer.pairing) }
  }
  /// A new code. Devices that are paired already keep working meanwhile.
  func makeCode() -> Pairing {
    cancelCode()
    let taken = Set(devices.map(\.pairing.port))
    let next = Pairing.fresh(
      mac: Self.name, hosts: Addresses.current(), port: (port..<port + 32).first { !taken.contains($0) } ?? port)
    offer = (next, Date().addingTimeInterval(Pairing.patience))
    lapse = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Pairing.patience))
      if !Task.isCancelled { self?.cancelCode() }
    }
    open(next)
    onChange()
    return next
  }
  func cancelCode() {
    lapse?.cancel()
    guard let old = offer?.pairing else { return }
    offer = nil
    doors.removeValue(forKey: old.name)?.cancel()
    onChange()
  }
  func forget(_ id: PairedDevice.ID) {
    devices.removeAll { $0.id == id }
    store.save(devices)
    doors.removeValue(forKey: id)?.cancel()
    guests.values.filter { $0.pairing.name == id }.forEach(gone)
    refresh()
  }
  private static let name: String = {
    let name = Host.current().localizedName ?? "Mac"
    return String(name.prefix(60))
  }()

  // MARK: The door

  /// Listen for the one device that knows this secret.
  private func open(_ expected: Pairing, tries: Int = 0) {
    doors.removeValue(forKey: expected.name)?.cancel()
    problem = ""
    let parameters = expected.parameters()
    parameters.allowLocalEndpointReuse = true
    // Always the same port, so the device also finds it where Bonjour doesn't reach.
    guard let door = try? NWListener(using: parameters, on: tries < 3 ? NWEndpoint.Port(rawValue: expected.port) ?? .any : .any) else {
      problem = "Your iPhone or iPad can’t connect, because this Mac didn’t open a port."
      return
    }
    door.service = NWListener.Service(name: expected.name, type: Pairing.service)
    door.newConnectionHandler = { [weak self] connection in
      MainActor.assumeIsolated { self?.welcome(connection, expected) }
    }
    door.stateUpdateHandler = { [weak self, weak door] state in
      MainActor.assumeIsolated {
        guard let self, let door, self.doors[expected.name] === door else { return }
        switch state {
        case .waiting(.posix(.EADDRINUSE)), .failed:
          // The last listener may still be closing, or the network is changing.
          door.cancel()
          if tries > 2 {
            self.problem = "Your iPhone or iPad can’t connect right now. Swoop keeps trying."
            self.onChange()
          }
          Task { [weak self] in
            try? await Task.sleep(for: .seconds(tries < 3 ? 1 : 10))
            if let self, self.doors[expected.name] === door { self.open(expected, tries: tries + 1) }
          }
        default: break
        }
      }
    }
    doors[expected.name] = door
    door.start(queue: .main)
  }
  /// Off for everyone.
  func shut() {
    doors.values.forEach { $0.cancel() }
    doors = [:]
    offer = nil
    lapse?.cancel()
    endCall(nil)
    if let card { close(card, "") }
    guests.values.forEach { $0.close() }
    guests = [:]
    refresh()
  }
  private func welcome(_ connection: NWConnection, _ expected: Pairing) {
    // A few at most, and none that only sits there.
    guard guests.count < 16 else { return connection.cancel() }
    let guest = Guest(connection, expected)
    guests[guest.id] = guest
    guest.onPacket = { [weak self, weak guest] packet in
      guard let self, let guest else { return }
      self.receive(packet, from: guest)
    }
    guest.onEnd = { [weak self, weak guest] in
      guard let self, let guest else { return }
      self.gone(guest)
    }
    guest.start()
  }
  private func gone(_ guest: Guest) {
    guard guests.removeValue(forKey: guest.id) != nil else { return }
    guest.close()
    if let card, card.guest == guest.id { close(card, "") }
    if guest.id == callerID { endCall(nil) }
    if talks.isEmpty { following = nil }
    refresh()
  }
  private func refresh() {
    let active = calling || watching
    if active, awake == nil {
      // A phone can't wake a display, so it stays on while one is looking.
      awake = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "An iPhone or iPad is using Swoop")
    } else if !active, let awake {
      ProcessInfo.processInfo.endActivity(awake)
      self.awake = nil
    }
    app?.showPhone(active)
    onChange()
  }

  // MARK: What the phone says

  private func receive(_ packet: Packet, from guest: Guest) {
    if packet.kind == .microphone {
      if guest.id == callerID { hear(packet.body) }
      return
    }
    guard let message = packet.fromPhone else { return }
    guard guest.channel != nil else {
      if case .hello(let version, let device, let channel) = message { greet(guest, version, device, channel) }
      return
    }
    if guest.channel == .screen {
      switch message {
      case .watch(let pixels, let display): show(guest, pixels, display)
      case .redraw: guest.cast?.redraw()
      case .press(let press): self.press(press, guest)
      default: break
      }
      return
    }
    switch message {
    case .kept: keep(guest)
    // Nothing else until the secret from the code is replaced.
    case _ where guest.renewed != nil: break
    case .say(let text): say(text, guest)
    case .call(true): startCall(guest)
    case .call(false): if guest.id == callerID { endCall(nil) }
    case .aloud(let on):
      guest.aloud = on
      if !on, guest.id == callerID { hush() }
    case .stop: stop()
    case .answer(let id, let yes): answer(id, yes, guest)
    case .askPassword: askPassword(guest)
    case .password(let id, let text): fill(id, text, guest)
    case .leavePassword(let id): if let card, card.id == id, card.guest == guest.id { close(card, "") }
    case .unpair: forget(guest.pairing.name)
    case .hello, .watch, .redraw, .press: break
    }
  }
  private func greet(_ guest: Guest, _ version: Int, _ device: Device, _ channel: PhoneMessage.Channel) {
    guard version == Link.version else {
      guest.send(.trouble(version > Link.version ? "Update Swoop on your Mac." : "Update Swoop on this device."))
      return guest.close(after: true)
    }
    let known = devices.firstIndex { $0.pairing.secret == guest.pairing.secret }
    guard known != nil || channel == .talk && offer?.pairing.secret == guest.pairing.secret else { return gone(guest) }
    guest.device = Device(id: String(device.id.prefix(60)), name: String(device.name.filter { !$0.isNewline }.prefix(40)))
    guest.channel = channel
    guest.renewed = known == nil ? guest.pairing.renewed() : nil
    // A device that comes back on another network leaves its old connection behind.
    guests.values.filter { $0.id != guest.id && $0.pairing.name == guest.pairing.name && $0.channel == channel }.forEach(gone)
    if let known, devices[known].device != guest.device {
      devices[known].device = guest.device
      store.save(devices)
    }
    guest.send(
      .welcome(
        Welcome(
          mac: Self.name, hosts: Addresses.current(), port: doors[guest.pairing.name]?.port?.rawValue ?? guest.pairing.port,
          displays: Self.displays, renewed: guest.renewed)))
    guard channel == .talk, known != nil else { return }
    follow(guest)
    refresh()
  }
  /// The device has the new secret, so the one in the code is worth nothing from here on.
  private func keep(_ guest: Guest) {
    guard let renewed = guest.renewed, offer?.pairing.secret == guest.pairing.secret else { return }
    // Paired again, it takes its own place.
    let before = devices.filter { $0.device.id == guest.device.id }
    let after = devices.filter { $0.device.id != guest.device.id } + [PairedDevice(device: guest.device, pairing: renewed)]
    guard store.save(after) else {
      guest.send(.trouble("This Mac couldn’t save the pairing in its keychain."))
      return guest.close(after: true)
    }
    (devices, guest.pairing, guest.renewed, offer) = (after, renewed, nil, nil)
    lapse?.cancel()
    for old in before {
      doors.removeValue(forKey: old.id)?.cancel()
      guests.values.filter { $0.pairing.name == old.id }.forEach(gone)
    }
    // Anyone else who came in with the code leaves.
    guests.values.filter { $0.id != guest.id && $0.pairing.name == renewed.name }.forEach(gone)
    if allowed { open(renewed) } else { allowed = true }
    follow(guest)
    refresh()
  }
  private static var displays: [Welcome.Display] {
    NSScreen.screens.compactMap { screen in
      (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
        Welcome.Display(id: $0.uint32Value, name: screen.localizedName)
      }
    }
  }

  // MARK: Requests

  private func say(_ text: String, _ guest: Guest) {
    let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
    guard !text.isEmpty, let app else { return }
    if Rules.isStop(text) { return stop() }
    if calling, guest.id == callerID, Goodbye.rest(of: text, moment) == "" { return endCall("") }
    // Typed out, it is exactly the password, so nothing is read into it.
    if let rest = SpokenPassword.opens(text) { return askPassword(guest, rest.isEmpty ? [] : [.add(rest)]) }
    guard session.flow == nil else { return guest.send(.trouble("Your Mac is in the middle of a dictation. Try again in a moment.")) }
    wake()
    hush()
    request = text
    app.host()
    session.enter(text)
  }
  private func stop() {
    hush()
    if session.recording { session.cancelAction("Stopped. Still listening.") } else { session.stop() }
  }
  private func answer(_ id: UUID, _ yes: Bool, _ guest: Guest?) {
    guard let waiting = session.proposal, waiting.id == id else { return guest?.send(.trouble("That question isn’t open any more.")) ?? () }
    hush()
    if yes {
      session.approve()
    } else if session.recording {
      session.cancelAction("Cancelled. Still listening.")
    } else {
      session.stop("Cancelled")
    }
  }
  /// The display may be asleep, and macOS only wakes it for a person.
  func wake() {
    var id = IOPMAssertionID(0)
    IOPMAssertionDeclareUserActivity("An iPhone or iPad is using Swoop" as CFString, kIOPMUserActiveRemote, &id)
  }

  // MARK: What the phone shows

  private func follow(_ guest: Guest) {
    if following == nil {
      // Whatever was going on before anyone connected isn't news to read out.
      state = now
      following = session.objectWillChange.receive(on: RunLoop.main)
        .throttle(for: .milliseconds(90), scheduler: RunLoop.main, latest: true)
        .sink { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
    }
    guest.send(.state(now))
  }
  private func update() {
    let next = now
    guard next != state else { return }
    let old = state
    state = next
    talks.forEach { $0.send(.state(next)) }
    if let question = next.question, question.yes.isEmpty, question.id != old.question?.id, ActionPolicy.secret(question.title), card == nil, let caller {
      // The answer is a password, so it goes on the card and not to Claude.
      askPassword(caller, quietly: true)
    }
    if caller?.aloud == true, let line = CallVoice.line(old, next) { speak(line) }
    let works = next.busy || next.question != nil
    guard works != (old.busy || old.question != nil) else { return }
    leaving?.cancel()
    if works {
      app?.showHosted()
    } else {
      leaving = Task { [weak self] in
        try? await Task.sleep(for: .seconds(6))
        if !Task.isCancelled { self?.app?.hideHosted() }
      }
    }
  }
  private var now: MacState {
    var now = MacState()
    if !session.goal.isEmpty { request = session.goal }
    now.request = session.mind.shown(request)
    now.status = session.status
    now.heard = session.microphone.isFar ? session.mind.shown(session.heard) : ""
    now.answer = String(session.result.prefix(6000))
    now.busy = session.busy
    now.listening = session.recording && session.microphone.isFar
    now.failed = session.failed
    now.front = session.target?.name ?? ""
    now.locked = AppDelegate.locked
    now.sees = session.screen
    if let waiting = session.proposal {
      now.question = Question(
        id: waiting.id, title: waiting.title, details: session.sealed ? "" : String(waiting.details.prefix(3000)),
        place: [waiting.targetName, waiting.place].filter { !$0.isEmpty }.joined(separator: " · "), yes: waiting.yes?.button ?? "Do It")
    } else if let text = session.pursuit?.question {
      if asked?.text != text { asked = (text, UUID()) }
      now.question = asked.map { Question(id: $0.id, title: $0.text) }
    } else {
      asked = nil
    }
    return now
  }

  // MARK: The call

  private func startCall(_ guest: Guest) {
    guard guest.id != callerID else { return }
    guard session.flow == nil else {
      return guest.send(.ended("Your Mac is in the middle of a dictation. Call again in a moment."))
    }
    if let caller {
      // Picked up on the other device.
      hush()
      caller.send(.ended("The call moved to your \(guest.device.name)."))
    }
    callerID = guest.id
    (said, playing, opened) = ("", 0, -10)
    wake()
    // One listener at a time. Whatever the Mac was hearing stops here.
    if session.recording, !session.microphone.isFar { _ = session.quiet() }
    if !session.recording { listen() }
    Task { _ = try? await talker.call(Request(op: "warmOutput")) }
    guest.send(.state(now))
    refresh()
  }
  private func listen() {
    let now = ProcessInfo.processInfo.systemUptime
    // Something keeps going wrong, so don't try again with each sound.
    guard now - opened > 2 else { return }
    opened = now
    app?.host()
    session.listen(keeping: true, far: true)
  }
  func endCall(_ why: String?) {
    guard calling else { return }
    hush()
    talker.cancel()
    if session.microphone.isFar { session.release() }
    if let why { caller?.send(.ended(why)) }
    callerID = nil
    refresh()
  }
  private func hear(_ data: Data) {
    guard calling, data.count <= 64_000, session.flow == nil else { return }
    if !session.recording { listen() }
    let samples = Sound.floats(data)
    guard !samples.isEmpty else { return }
    session.microphone.add(.init(data: samples.withUnsafeBytes { Data($0) }, rate: Sound.microphoneRate))
  }
  /// Words from the phone, before Swoop acts on them.
  private func hears(_ text: String, _ ended: Bool) -> Bool {
    if let taken = keepsPrivate(text, ended) { return taken }
    #if LAB
      Lab.note("hears \(ended ? "whole" : "part") “\(text)”, talking \(ProcessInfo.processInfo.systemUptime < playing), said “\(said)”")
    #endif
    if ProcessInfo.processInfo.systemUptime < playing {
      if CallVoice.isEcho(text, of: said) { return true }
      // They are talking over it, so it stops talking.
      if text.split(separator: " ").count > 1 || Rules.isStop(text) { hush() }
    }
    guard ended else { return false }
    if let rest = Goodbye.rest(of: text, moment), let caller {
      Task {
        self.endCall("")
        // “Open Safari and then hang up.”
        if !rest.isEmpty { self.say(Spoken.fix(self.session.mind.spelled(rest)), caller) }
      }
      return true
    }
    if let waiting = session.proposal, let yes = CallVoice.reply(text) {
      answer(waiting.id, yes, caller)
      return true
    }
    return false
  }
  /// What a goodbye could be besides the end of the call.
  private var moment: Goodbye.Moment {
    session.typist != nil ? .typing : session.pursuit?.question != nil ? .answering : .open
  }
  /// True for words that may be a password. They are handled here and go no further.
  private func keepsPrivate(_ text: String, _ ended: Bool) -> Bool? {
    guard let caller else { return nil }
    if let card, card.guest == caller.id {
      if ProcessInfo.processInfo.systemUptime < playing {
        if CallVoice.isEcho(text, of: said) { return true }
        hush()
      }
      guard ended else { return true }
      if Goodbye.rest(of: text, .answering) == "" { Task { self.endCall("") } } else { spell(text, card) }
      return true
    }
    if SpokenPassword.mayOpen(text) {
      guard ended else { return true }
      guard let rest = SpokenPassword.opens(text) else { return nil }
      hush()
      askPassword(caller, SpokenPassword.read(rest))
      return true
    }
    if ended, let words = SpokenPassword.fills(text) {
      hush()
      askPassword(caller, SpokenPassword.read(words))
      return true
    }
    return nil
  }
  func speak(_ line: String) {
    saying?.cancel()
    said = line
    #if LAB
      Lab.note("speaks “\(line)”")
    #endif
    saying = Task { [weak self] in
      for piece in CallVoice.pieces(line) {
        guard let self, !Task.isCancelled, let reply = try? await self.talker.call(Request(op: "speak", text: piece)),
          !Task.isCancelled, self.calling, let wave = reply.audio.flatMap(Sound.wave)
        else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // What was heard arrives a moment after it was said.
        self.playing = max(now, self.playing - 1.5) + Double(wave.pcm.count / 2) / Double(wave.rate) + 1.5
        self.caller?.send(Sound.speech(wave.pcm, rate: wave.rate))
      }
    }
  }
  private func hush() {
    saying?.cancel()
    saying = nil
    guard ProcessInfo.processInfo.systemUptime < playing else { return }
    playing = 0
    #if LAB
      Lab.note("hush")
    #endif
    caller?.send(.hush)
  }

  /// The person at the Mac ends whatever the phone is doing.
  func dismiss() {
    endCall("The call was ended on your Mac.")
    for guest in guests.values where guest.cast != nil {
      guest.send(.trouble("Your Mac stopped sharing its screen."))
      guest.close(after: true)
      guests[guest.id] = nil
    }
    refresh()
  }

  // MARK: The screen

  private func show(_ guest: Guest, _ pixels: Int, _ display: UInt32?) {
    session.refreshPermissions()
    guard session.screen else {
      guest.send(.trouble("Turn on Screen Recording for Swoop on your Mac, in its Settings."))
      return
    }
    wake()
    let cast = guest.cast ?? ScreenCast(guest.connection)
    guest.cast = cast
    cast.onEnd = { [weak self, weak guest] text in
      guard let guest else { return }
      guest.cast = nil
      guest.send(.trouble(text))
      self?.refresh()
    }
    Task {
      do {
        try await cast.start(display: display, pixels: min(max(pixels, 640), 3840))
      } catch {
        cast.stop()
        guest.cast = nil
        guest.send(.trouble("The screen can’t be shown. " + error.localizedDescription))
        refresh()
      }
    }
    refresh()
  }
}

extension Assent {
  var button: String {
    switch self {
    case .send: return "Send"
    case .delete: return "Delete"
    case .pay: return "Pay"
    case .act: return "Do It"
    }
  }
}

extension AppDelegate {
  /// The menu bar shows that a phone is on a call or looking at the screen.
  func showPhone(_ active: Bool) {
    item?.button?.image = NSImage(
      systemSymbolName: active ? "iphone.radiowaves.left.and.right" : "paperplane.fill",
      accessibilityDescription: active ? "Swoop, in use by your iPhone or iPad" : "Swoop")
  }
}

/// One connection from an iPhone or iPad.
@MainActor
final class Guest {
  let id = UUID()
  let connection: NWConnection
  var pairing: Pairing
  var renewed: Pairing?
  var device = Device(id: "", name: "")
  var aloud = true
  var channel: PhoneMessage.Channel?
  var cast: ScreenCast?
  var presses = PressCount()
  /// Presses go one after the other.
  var pressing: Task<Void, Never>?
  var onPacket: (Packet) -> Void = { _ in }
  var onEnd: () -> Void = {}
  private var reader = PacketReader()
  private var closed = false

  init(_ connection: NWConnection, _ pairing: Pairing) {
    (self.connection, self.pairing) = (connection, pairing)
  }
  func start() {
    connection.stateUpdateHandler = { [weak self] state in
      MainActor.assumeIsolated {
        guard let self else { return }
        switch state {
        case .ready: self.read()
        case .failed, .cancelled, .waiting: self.onEnd()
        default: break
        }
      }
    }
    connection.start(queue: .main)
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(10))
      if let self, self.channel == nil { self.onEnd() }
    }
  }
  private func read() {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, done, error in
      MainActor.assumeIsolated {
        guard let self, !self.closed else { return }
        if let data {
          guard let packets = try? self.reader.add(data) else { return self.onEnd() }
          packets.forEach(self.onPacket)
        }
        if done || error != nil { self.onEnd() } else { self.read() }
      }
    }
  }
  func send(_ message: MacMessage) {
    if let packet = try? Packet(message) { send(packet) }
  }
  func send(_ packet: Packet) {
    guard !closed else { return }
    connection.send(content: packet.data, completion: .idempotent)
  }
  func close(after: Bool = false) {
    guard !closed else { return }
    closed = true
    cast?.stop()
    cast = nil
    if after {
      connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [connection] _ in connection.cancel() })
    } else {
      connection.cancel()
    }
  }
}
