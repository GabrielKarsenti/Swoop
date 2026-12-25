import Foundation

/// The version of what the phone and the Mac say to each other.
public enum Link {
  public static let version = 1
  static let encoder = JSONEncoder()
  static let decoder = JSONDecoder()
}

/// From the phone.
public enum PhoneMessage: Codable, Equatable, Sendable {
  /// A connection is for one thing, so pictures never hold up what is being said.
  public enum Channel: String, Codable, Sendable { case talk, screen }
  case hello(version: Int, device: Device, channel: Channel)
  /// The secret that replaces the one in the code is in the phone’s keychain.
  case kept
  case say(String)
  /// A call begins or ends.
  case call(Bool)
  /// Read answers out loud.
  case aloud(Bool)
  case stop
  /// Yes or no to the question with this ID.
  case answer(UUID, Bool)
  /// Send the screen, this many pixels along its long side. No display means the one in use.
  case watch(pixels: Int, display: UInt32?)
  /// The phone can’t show the last picture, so the next one has to stand on its own.
  case redraw
  /// The person put their own finger on the picture. Only this makes a press, never a request.
  case press(Press)
  /// Is there a password box in front?
  case askPassword
  /// For the box with this ID only. It is typed there once and kept nowhere.
  case password(UUID, String)
  case leavePassword(UUID)
  /// The person forgot this Mac on the phone, so the Mac forgets the phone.
  case unpair
}

/// A place on the picture of the Mac’s screen, from 0 to 1 across and down.
public struct Press: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  /// The right mouse button, for a finger that stays down.
  public var isSecondary: Bool
  public init(x: Double, y: Double, isSecondary: Bool = false) { (self.x, self.y, self.isSecondary) = (x, y, isSecondary) }
  /// Where that is on the display the picture shows. Nothing outside of it can be pressed.
  public func point(on display: CGRect) -> CGPoint? {
    guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y), display.width > 1, display.height > 1 else { return nil }
    return CGPoint(x: display.minX + min(x * display.width, display.width - 1), y: display.minY + min(y * display.height, display.height - 1))
  }
}
/// Tells one press from a double press, like the Mac does for its own mouse.
public struct PressCount: Sendable {
  private var last: (point: CGPoint, time: Double, count: Int)?
  public init() {}
  public mutating func add(_ point: CGPoint, at time: Double, within interval: Double) -> Int {
    var count = 1
    // A finger doesn’t land on the same spot twice.
    if let last, time - last.time <= interval, hypot(point.x - last.point.x, point.y - last.point.y) < 12, last.count < 3 { count = last.count + 1 }
    last = (point, time, count)
    return count
  }
}

/// The iPhone or iPad that is asking.
public struct Device: Codable, Equatable, Sendable {
  /// Stays the same when the device is paired again, so it isn’t listed twice.
  public var id: String
  public var name: String
  public init(id: String, name: String) { (self.id, self.name) = (id, name) }
}

/// From the Mac.
public enum MacMessage: Codable, Equatable, Sendable {
  case welcome(Welcome)
  case state(MacState)
  /// Stop playing what Swoop was saying.
  case hush
  /// The Mac ended the call.
  case ended(String)
  /// Something didn’t work, in words for the person.
  case trouble(String)
  /// A press that wasn’t made, and why. The picture goes on.
  case unpressed(String)
  /// Opens the password card, on the device that asked and on no other.
  case passwordBox(PasswordBox)
  case passwordSaid(UUID, [PasswordEdit])
  /// Closes the card, with why if it wasn’t typed.
  case passwordOver(UUID, String)
}

public struct Welcome: Codable, Equatable, Sendable {
  public struct Display: Codable, Equatable, Sendable, Identifiable {
    public var id: UInt32
    public var name: String
    public init(id: UInt32, name: String) { (self.id, self.name) = (id, name) }
  }
  public var version: Int
  public var mac: String
  public var hosts: [String]
  public var port: UInt16
  public var displays: [Display]
  /// Only after a code was used: what to connect with from now on.
  public var renewed: Pairing?
  /// Knows the password card. A Mac from before it doesn’t say.
  public var takesPasswords: Bool?
  public init(
    version: Int = Link.version, mac: String, hosts: [String], port: UInt16, displays: [Display], renewed: Pairing? = nil, takesPasswords: Bool? = true
  ) {
    (self.version, self.mac, self.hosts, self.port, self.displays) = (version, mac, hosts, port, displays)
    (self.renewed, self.takesPasswords) = (renewed, takesPasswords)
  }
}

/// Something Swoop needs before it goes on.
public struct Question: Codable, Equatable, Sendable, Identifiable {
  public var id: UUID
  public var title: String
  /// Exactly what will be sent, deleted or bought.
  public var details: String
  public var place: String
  /// The word on the button that says yes. Empty when it needs an answer in words.
  public var yes: String
  public init(id: UUID, title: String, details: String = "", place: String = "", yes: String = "") {
    (self.id, self.title, self.details, self.place, self.yes) = (id, title, details, place, yes)
  }
}

/// What the phone shows of the Mac.
public struct MacState: Codable, Equatable, Sendable {
  /// “Opening Safari…”
  public var status = ""
  /// What is being said right now.
  public var heard = ""
  public var request = ""
  public var answer = ""
  public var busy = false
  public var listening = false
  public var failed = false
  public var question: Question?
  public var front = ""
  public var locked = false
  /// Screen Recording is allowed.
  public var sees = false
  public init() {}
}

extension Packet {
  public init(_ message: PhoneMessage) throws {
    self.init(.message, try Link.encoder.encode(message))
  }
  public init(_ message: MacMessage) throws {
    self.init(.message, try Link.encoder.encode(message))
  }
  public var fromPhone: PhoneMessage? {
    kind == .message ? try? Link.decoder.decode(PhoneMessage.self, from: body) : nil
  }
  public var fromMac: MacMessage? {
    kind == .message ? try? Link.decoder.decode(MacMessage.self, from: body) : nil
  }
}

/// How to read HEVC pictures.
public struct PictureFormat: Codable, Equatable, Sendable {
  public var sets: [Data]
  public var width: Int
  public var height: Int
  public init(sets: [Data], width: Int, height: Int) {
    (self.sets, self.width, self.height) = (sets, width, height)
  }
  public var packet: Packet? { (try? Link.encoder.encode(self)).map { Packet(.format, $0) } }
  public init?(_ packet: Packet) {
    guard packet.kind == .format, let format = try? Link.decoder.decode(Self.self, from: packet.body),
      (3...8).contains(format.sets.count), format.width > 0, format.height > 0
    else { return nil }
    self = format
  }
}
