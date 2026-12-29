import Foundation
import Network
import os

/// One encrypted connection to a computer with Swoop. The phone apps use it for the Mac, and the Mac for other computers.
public final class Wire: Sendable {
  public enum Failure: LocalizedError {
    case unreachable, refused, forgotten, closed
    public var isRefusal: Bool { self == .refused || self == .forgotten }
    public var errorDescription: String? {
      switch self {
      case .unreachable: String(localized: "Your Mac can’t be reached.")
      case .refused, .forgotten: String(localized: "Your Mac doesn’t know this device any more. Pair it again.")
      case .closed: String(localized: "The connection to your Mac was lost.")
      }
    }
  }
  private let connection: NWConnection
  private let queue: DispatchQueue
  public let packets: AsyncThrowingStream<Packet, any Error>
  private let feed: AsyncThrowingStream<Packet, any Error>.Continuation
  private let isLeaving = OSAllocatedUnfairLock(initialState: false)
  private let opening = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: nil)

  private init(_ endpoint: NWEndpoint, _ pairing: Pairing, _ channel: PhoneMessage.Channel) {
    let parameters = pairing.parameters()
    parameters.includePeerToPeer = true
    parameters.serviceClass = channel == .talk ? .interactiveVoice : .interactiveVideo
    connection = NWConnection(to: endpoint, using: parameters)
    queue = DispatchQueue(label: "swoop." + channel.rawValue, qos: .userInteractive)
    (packets, feed) = AsyncThrowingStream.makeStream()
  }
  deinit { connection.cancel() }

  private func open() async throws {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        opening.withLock { $0 = continuation }
        connection.stateUpdateHandler = { [weak self] state in
          guard let self else { return }
          switch state {
          case .ready:
            self.settle(nil)
            self.read(PacketReader())
          // The Mac answered, but doesn't know this secret.
          case .waiting(.tls), .failed(.tls): self.end(Failure.refused)
          case .waiting: self.end(Failure.unreachable)
          case .failed: self.end(Failure.closed)
          case .cancelled: self.end(CancellationError())
          default: break
          }
        }
        connection.viabilityUpdateHandler = { [weak self] viable in
          guard let self, !viable else { return }
          // The network went away. Give it a moment, then look for another way.
          self.queue.asyncAfter(deadline: .now() + 2) {
            if self.connection.currentPath?.status != .satisfied { self.end(Failure.closed) }
          }
        }
        connection.start(queue: queue)
      }
    } onCancel: {
      connection.cancel()
    }
  }
  private func settle(_ error: (any Error)?) {
    let waiting = opening.withLock { held in
      defer { held = nil }
      return held
    }
    if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
  }
  private func end(_ error: any Error) {
    settle(error)
    feed.finish(throwing: error)
    connection.cancel()
  }
  private func read(_ reader: PacketReader) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self] data, _, done, error in
      guard let self else { return }
      var reader = reader
      if let data {
        do {
          for packet in try reader.add(data) { self.feed.yield(packet) }
        } catch {
          return self.end(error)
        }
      }
      if done || error != nil { self.end(Failure.closed) } else { self.read(reader) }
    }
  }
  public func send(_ message: PhoneMessage) {
    if let packet = try? Packet(message) { send(packet) }
  }
  public func send(_ packet: Packet) {
    connection.send(content: packet.data, completion: .idempotent)
  }
  /// With `after`, what was sent before still arrives, whoever closes this in the meantime.
  public func close(after: Bool = false) {
    guard after else {
      if !isLeaving.withLock({ $0 }) { connection.cancel() }
      return
    }
    isLeaving.withLock { $0 = true }
    connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [self] _ in connection.cancel() })
  }
  /// Mobile data or a hotspot, where big pictures cost money.
  public var isExpensive: Bool { connection.currentPath?.isExpensive == true }

  // MARK: Finding the Mac

  /// Looks on the local network and at the addresses the Mac had last, and takes the first that
  /// proves it is the paired Mac.
  /// Without `wakes`, a Mac that sleeps isn't woken up for it.
  public static func connect(_ pairing: Pairing, _ channel: PhoneMessage.Channel, as device: Device, wakes: Bool = true) async throws -> (Wire, Welcome) {
    if wakes { wake(pairing) }
    return try await withThrowingTaskGroup(of: (Wire, Welcome).self) { group in
      group.addTask {
        guard let endpoint = await browse(pairing.name) else { throw Failure.unreachable }
        do {
          return try await greet(endpoint, pairing, channel, device)
        } catch Failure.refused {
          // It carries the right name, so this is the Mac, and it is sure.
          throw Failure.forgotten
        }
      }
      for host in pairing.hosts {
        group.addTask {
          try await greet(.hostPort(host: .init(host), port: .init(rawValue: pairing.port)!), pairing, channel, device)
        }
      }
      group.addTask {
        try await Task.sleep(for: .seconds(9))
        throw Failure.unreachable
      }
      defer { group.cancelAll() }
      var worst: any Error = Failure.unreachable
      var left = pairing.hosts.count + 1
      while let result = await group.nextResult() {
        switch result {
        case .success(let found): return found
        case .failure(let error):
          if case Failure.forgotten = error { throw error }
          if case Failure.refused = error, (worst as? Failure) != .refused {
            worst = error
            // Another way may still get in, but not for long.
            group.addTask {
              try await Task.sleep(for: .seconds(2))
              throw Failure.forgotten
            }
          }
          left -= 1
          if left == 0 { throw worst }
        }
      }
      throw worst
    }
  }
  private static func greet(_ endpoint: NWEndpoint, _ pairing: Pairing, _ channel: PhoneMessage.Channel, _ device: Device) async throws -> (Wire, Welcome) {
    let wire = Wire(endpoint, pairing, channel)
    try await wire.open()
    wire.send(.hello(version: Link.version, device: device, channel: channel))
    for try await packet in wire.packets {
      switch packet.fromMac {
      case .welcome(let welcome): return (wire, welcome)
      case .trouble(let text): throw Trouble(text)
      default: continue
      }
    }
    throw Failure.closed
  }
  /// A sleeping Mac at home wakes up when it is called, because an Apple TV or HomePod answers for it.
  /// This does the same where there is none.
  private static func wake(_ pairing: Pairing) {
    DispatchQueue.global(qos: .utility).async { MagicPacket.send(for: pairing.wakes ?? [], to: pairing.hosts) }
  }
  private static func browse(_ name: String) async -> NWEndpoint? {
    let parameters = NWParameters()
    parameters.includePeerToPeer = true
    let browser = NWBrowser(for: .bonjour(type: Pairing.service, domain: nil), using: parameters)
    let (found, feed) = AsyncStream<NWEndpoint>.makeStream()
    browser.browseResultsChangedHandler = { results, _ in
      for result in results {
        if case .service(name, _, _, _) = result.endpoint { feed.yield(result.endpoint) }
      }
    }
    browser.stateUpdateHandler = { state in
      if case .failed = state { feed.finish() }
    }
    browser.start(queue: .global(qos: .userInitiated))
    defer { browser.cancel() }
    return await found.first { _ in true }
  }
}

/// Something to tell the person, in the Mac's or the app's words.
public struct Trouble: LocalizedError {
  public let text: String
  public init(_ text: String) { self.text = text }
  public var errorDescription: String? { text }
}
