import Foundation

/// One piece of what the phone and the Mac send each other: a kind, a length and the bytes.
public struct Packet: Equatable, Sendable {
  public enum Kind: UInt8, Sendable {
    /// JSON. A `PhoneMessage` from the phone, a `MacMessage` from the Mac.
    case message = 1
    /// 16-bit mono sound at 16 kHz, from the phone’s microphone.
    case microphone = 2
    /// 16-bit mono sound of Swoop speaking. The first four bytes are the sample rate.
    case speech = 3
    /// How to read the pictures that follow.
    case format = 4
    /// One picture of the screen. The first byte is 1 when it stands on its own.
    case picture = 5
  }

  public static let limit = 12_000_000
  public var kind: Kind
  public var body: Data

  public init(_ kind: Kind, _ body: Data) {
    (self.kind, self.body) = (kind, body)
  }

  public var data: Data {
    var data = Data([kind.rawValue])
    data.append(Bytes.number(UInt32(body.count)))
    data.append(body)
    return data
  }
}

public enum Bytes {
  public static func number(_ value: UInt32) -> Data {
    withUnsafeBytes(of: value.bigEndian) { Data($0) }
  }
  public static func number(in data: Data) -> UInt32 {
    data.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
  }
}

/// Puts packets back together, however the network cut them up.
public struct PacketReader: Sendable {
  public enum Failure: Error { case unreadable }
  private var buffer = Data()
  public init() {}

  public mutating func add(_ data: Data) throws -> [Packet] {
    buffer.append(data)
    var packets: [Packet] = []
    while buffer.count >= 5 {
      let start = buffer.startIndex
      let length = Int(Bytes.number(in: buffer[(start + 1)...]))
      guard let kind = Packet.Kind(rawValue: buffer[start]), length <= Packet.limit else {
        throw Failure.unreadable
      }
      guard buffer.count >= 5 + length else { break }
      packets.append(Packet(kind, Data(buffer[(start + 5)..<(start + 5 + length)])))
      buffer = Data(buffer[(start + 5 + length)...])
    }
    return packets
  }
}
