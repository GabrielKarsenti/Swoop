import AppKit
import Observation
import Policy

/// The other computers this Mac controls: a Windows PC or another Mac with Swoop on it. To them, this Mac is a device
/// like an iPhone, so each one keeps its own rules about what may be done there.
@MainActor
@Observable
final class Computers {
  private(set) var all = [OtherComputer]()
  /// Why the last code didn't work, or what is going on with it.
  private(set) var notice = ""
  private(set) var isPairing = false
  /// Nil in a check, which keeps nothing.
  @ObservationIgnored private let store: ComputerStore?

  init(_ store: ComputerStore?) {
    self.store = store
    all = (store?.load() ?? []).map { OtherComputer($0) }
    all.forEach(follow)
  }

  /// How the others know this Mac. The number stays the same when it is paired again.
  static var device: Device {
    let key = "computerID"
    let id = UserDefaults.standard.string(forKey: key) ?? UUID().uuidString
    UserDefaults.standard.set(id, forKey: key)
    return Device(id: id, name: Host.current().localizedName ?? "Mac")
  }

  /// Reads the link that the other computer shows. True once both have a secret that was never on a screen.
  @discardableResult
  func pair(_ text: String) async -> Bool {
    guard !isPairing else { return false }
    guard let code = Pairing(link: text) else {
      notice = "That isn’t a pairing link from Swoop on another computer."
      return false
    }
    (isPairing, notice) = (true, "Connecting to \(code.mac)…")
    defer { isPairing = false }
    do {
      let (wire, welcome) = try await Wire.connect(code, .talk, as: Self.device)
      guard var new = welcome.renewed, new.name == code.name else {
        wire.close()
        throw Wire.Failure.forgotten
      }
      new.mac = welcome.mac
      // Kept here first. If that fails, the other computer never counts this Mac as paired.
      // One with the same name is the same computer, paired again.
      let others = all.filter { $0.name != new.mac }
      guard store?.save(others.map(\.pairing) + [new]) != false else {
        wire.close()
        throw Trouble("The Keychain didn’t keep the pairing, so nothing was changed.")
      }
      wire.send(.kept)
      all.filter { $0.name == new.mac }.forEach { $0.rest() }
      let computer = OtherComputer(new)
      follow(computer)
      all = others + [computer]
      notice = ""
      // On the same connection, since a new one could be there before it has kept the secret.
      computer.connect(over: (wire, welcome))
      let end = ContinuousClock.now + .seconds(6)
      while !computer.hasAnswered, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
      computer.isWatched = isLooking
      if !computer.hasAnswered { notice = "\(new.mac) didn’t confirm the pairing. If it stays away, forget it here and pair it again." }
      return computer.hasAnswered
    } catch let failure as Wire.Failure {
      notice = failure.isRefusal ? "That link was used already or is too old. Make a new one on the other computer." : "\(code.mac) can’t be reached. Is it on, and on the same network or on Tailscale?"
    } catch {
      notice = error.localizedDescription
    }
    return false
  }
  /// Where it was last found is where it is looked for next time.
  private func follow(_ computer: OtherComputer) {
    computer.onMove = { [weak self] in
      guard let self else { return }
      store?.save(all.map(\.pairing))
    }
  }
  func forget(_ computer: OtherComputer) {
    computer.unpair()
    all.removeAll { $0.id == computer.id }
    store?.save(all.map(\.pairing))
  }
  /// While somebody looks at the list, it says who can be reached.
  func look(_ on: Bool) {
    isLooking = on
    all.forEach { $0.isWatched = on }
  }
  @ObservationIgnored private var isLooking = false
  /// For pictures of the window, which never show the real ones.
  func use(_ samples: [OtherComputer]) { all = samples }
  func named(_ name: String) -> OtherComputer? { all.first { $0.name == name } }
}

/// One other computer: the connection to it, and what its Swoop is doing.
@MainActor
@Observable
final class OtherComputer: Identifiable {
  enum Phase: Equatable { case resting, looking, connected, away(String) }
  nonisolated let id: String
  private(set) var pairing: Pairing
  private(set) var phase = Phase.resting
  private(set) var state = MacState()
  /// Something it said that isn't an answer, such as why a question can't be answered any more.
  private(set) var trouble = ""
  @ObservationIgnored var onMove: () -> Void = {}
  /// Its card is on the screen.
  @ObservationIgnored var isWatched = false {
    didSet { isWatched ? connect() : restIfIdle() }
  }
  @ObservationIgnored private var wire: Wire?
  @ObservationIgnored private var loop: Task<Void, Never>?
  /// Goes up with each message, so an old answer is never taken for a new one.
  @ObservationIgnored private var heard = 0
  @ObservationIgnored private var asking = 0

  init(_ pairing: Pairing) { (self.pairing, id) = (pairing, pairing.name) }
  /// For pictures. It never connects to anything.
  init(sample name: String, _ phase: Phase, _ state: MacState = MacState()) {
    let pairing = Pairing.fresh(mac: name)
    (self.pairing, id) = (pairing, pairing.name)
    (self.phase, self.state) = (phase, state)
    loop = Task {}
  }
  var name: String { pairing.mac }
  var isConnected: Bool { phase == .connected }
  var hasAnswered: Bool { heard > 0 }

  func connect(over open: (Wire, Welcome)? = nil) {
    guard loop == nil else { return }
    loop = Task { [weak self] in
      var open = open
      while !Task.isCancelled {
        await self?.visit(over: open)
        open = nil
        // It was gone or left.
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }
  func rest() {
    loop?.cancel()
    loop = nil
    wire?.close()
    wire = nil
    (phase, trouble) = (.resting, "")
  }
  /// Nobody looks at it and nothing goes on there, so the connection goes.
  func restIfIdle() { if !isWatched, asking == 0, !state.busy, state.question == nil { rest() } }
  func unpair() {
    wire?.send(.unpair)
    wire?.close(after: true)
    wire = nil
    rest()
  }
  private func visit(over open: (Wire, Welcome)?) async {
    if !isConnected { phase = .looking }
    do {
      let (wire, welcome) = if let open { open } else { try await Wire.connect(pairing, .talk, as: Computers.device, wakes: asking > 0) }
      guard !Task.isCancelled else { return wire.close() }
      self.wire = wire
      // It may have moved to another network.
      let old = pairing
      (pairing.hosts, pairing.port, pairing.wakes) = (Array(welcome.hosts.prefix(8)), welcome.port, welcome.wakes)
      if pairing != old { onMove() }
      (phase, trouble) = (.connected, "")
      for try await packet in wire.packets {
        guard !Task.isCancelled else { break }
        switch packet.fromMac {
        case .state(let new): (state, heard) = (new, heard + 1)
        case .trouble(let text): (trouble, heard) = (String(text.prefix(300)), heard + 1)
        default: break
        }
      }
      if !Task.isCancelled { phase = .looking }
    } catch where Task.isCancelled {
      return
    } catch let failure as Wire.Failure where failure.isRefusal {
      phase = .away("It doesn’t know this Mac any more. Pair it again.")
    } catch let said as Trouble {
      phase = .away(said.text)
    } catch {
      phase = .away("Can’t be reached.")
    }
    if !Task.isCancelled { wire = nil }
  }

  // MARK: Asking

  func stop() { wire?.send(.stop) }
  func answer(_ question: Question, _ yes: Bool) { wire?.send(.answer(question.id, yes)) }

  /// Sends a request and waits for what came of it. `onStatus` gets “Opening Notepad…” on the way.
  func ask(_ text: String, onStatus: (String) -> Void = { _ in }) async throws -> String {
    asking += 1
    defer {
      asking -= 1
      // The next request often follows soon.
      Task { [weak self] in
        try? await Task.sleep(for: .seconds(60))
        self?.restIfIdle()
      }
    }
    connect()
    onStatus("Connecting to \(name)…")
    let end = ContinuousClock.now + .seconds(12)
    while !isConnected {
      if case .away(let why) = phase { throw Problem("\(name): \(why)") }
      guard ContinuousClock.now < end else { throw Problem("\(name) can’t be reached. Is it on and awake?") }
      try await Task.sleep(for: .milliseconds(80))
    }
    guard let wire else { throw Problem("\(name) can’t be reached.") }
    // There is no answer to wait for.
    if Rules.isStop(text) {
      wire.send(.stop)
      return "Told \(name) to stop."
    }
    let before = heard
    trouble = ""
    wire.send(.say(text))
    onStatus("Asking \(name)…")
    // What it shows may still be about something older, until it has this request or was seen to begin.
    var isOurs = false, last = before, quiet = ContinuousClock.now
    do {
      while true {
        try await Task.sleep(for: .milliseconds(80))
        guard isConnected, self.wire === wire else { throw Problem("The connection to \(name) was lost. What it was doing may still go on there.") }
        if heard != last { (last, quiet) = (heard, .now) }
        if !trouble.isEmpty { throw Problem("\(name): \(trouble)") }
        if heard > before, state.busy || state.request == text { isOurs = true }
        guard isOurs else {
          if ContinuousClock.now - quiet > .seconds(20) { throw Problem("\(name) didn’t answer.") }
          continue
        }
        if let question = state.question { return "\(name) asks first: “\(question.title)” You can answer it on the Computers page." }
        if state.busy {
          if !state.status.isEmpty { onStatus("\(name): \(state.status)") }
          continue
        }
        // It may only be between two steps.
        guard ContinuousClock.now - quiet > .milliseconds(500) else { continue }
        let said = String((state.answer.isEmpty ? state.status : state.answer).prefix(6000))
        if state.failed { throw Problem("\(name): \(said.isEmpty ? "That didn’t work." : said)") }
        return "\(name): \(said.isEmpty ? "Done." : said)"
      }
    } catch is CancellationError {
      wire.send(.stop)
      throw CancellationError()
    }
  }
}
