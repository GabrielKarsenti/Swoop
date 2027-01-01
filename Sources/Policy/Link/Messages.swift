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
  public enum Channel: String, Codable, Sendable {
    case talk, screen
    /// One question and its answer, for a widget or a notification. Several may be open, and none keeps the Mac awake.
    case glance
  }
  case hello(version: Int, device: Device, channel: Channel)
  /// The secret that replaces the one in the code is in the phone’s keychain.
  case kept
  case say(String)
  /// A call begins or ends.
  case call(Bool)
  /// On a call the person pressed to talk, or pressed again because they are done. From the first one on,
  /// a pause ends nothing. A phone from before this never sends it.
  case talk(Bool)
  /// The Mac tells by itself when they are done talking, and nobody has to press. `talk(false)` still sends at once.
  /// Only to a Mac that says `guessesEnd`.
  case guess(Bool)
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
  /// Three fingers went across the picture.
  case swipe(Swipe)
  /// A finger moves on the picture with the hand on.
  case finger(Finger)
  /// The person types on their own keyboard, and it goes where the Mac's cursor is. Kept nowhere.
  case type(Typed)
  /// Yes or no to the question with this ID on the Mac's screen, which only came from `asks`. Only the person's own finger makes it, like `press`.
  case decide(UUID, Bool)
  /// One key or shortcut, such as “return”, “left” or “cmd+a”.
  case key(String)
  /// Is there a password box in front?
  case askPassword
  /// For the box with this ID only. It is typed there once and kept nowhere.
  case password(UUID, String)
  case leavePassword(UUID)
  /// The person forgot this Mac on the phone, so the Mac forgets the phone.
  case unpair
  /// Send `care`, and again when it changes, until this is false.
  case care(Bool)
  /// Keep the Mac awake. Nil lets it sleep again.
  case awake(AwakeRule?)
  case sleep
  case lock
  /// One of the switches in `care`.
  case flip(String, Bool)
  /// The two battery levels in `care`.
  case floors(saver: Int, floor: Int)
  /// The chats that have these words, or the newest ones.
  case chats(String)
  case chat(String, summarized: Bool)
  /// Only to a Mac whose `care` has Noctal.
  case noctal(NoctalWish)
  /// Send `usage`, and again when it changes, until this is false. Only to a Mac that says `tellsUsage`.
  case usage(Bool)
  /// Ask Claude and Codex for new numbers now.
  case checkUsage
  /// Send `glance`, and with true again when it changes, until this is false. Only to a Mac that says `glances`.
  case glance(Bool)
  /// Keep the Mac awake an hour more than now, whatever the rule is by then. Only to a Mac that says `glances`.
  case longer
  // The rest of Noctal. Only to a Mac that says `tellsHistory`.
  /// Send `history` once.
  case history
  /// Send `cost` for this chat.
  case cost(String)
  /// Send `apps`.
  case apps
  /// Open this chat on the Mac, in the app or on the site it belongs to, or the folder it works in.
  case show(chat: String, folder: Bool)
  /// A part of an export. The next one waits for `export` from the Mac.
  case export(ExportPart)
}

/// A place on the picture of the Mac’s screen, from 0 to 1 across and down.
public struct Press: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  /// The right mouse button, for a finger that stays down.
  public var isSecondary: Bool
  public var keys: [HeldKey]?
  public init(x: Double, y: Double, isSecondary: Bool = false, keys: [HeldKey]? = nil) {
    (self.x, self.y, self.isSecondary, self.keys) = (x, y, isSecondary, keys)
  }
  /// Where that is on the display the picture shows. Nothing outside of it can be pressed.
  public func point(on display: CGRect) -> CGPoint? {
    guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y), display.width > 1, display.height > 1 else { return nil }
    return CGPoint(x: display.minX + min(x * display.width, display.width - 1), y: display.minY + min(y * display.height, display.height - 1))
  }
}
/// Which way three fingers went, with the meaning they have on the Mac's trackpad: left and right go to
/// the next desktop or full-screen app, up shows every window and down the windows of one app.
public enum Swipe: String, Codable, Equatable, Sendable {
  case left, right, up, down
  /// From how far they went, in points. Nil until that is far enough and clearly one way.
  public init?(_ x: Double, _ y: Double) {
    guard max(abs(x), abs(y)) >= 36, max(abs(x), abs(y)) > min(abs(x), abs(y)) * 1.3 else { return nil }
    self = abs(x) > abs(y) ? (x < 0 ? .left : .right) : (y < 0 ? .up : .down)
  }
}
/// What changed on the phone's keyboard. When it corrects a word, the wrong letters go first.
public struct Typed: Codable, Equatable, Sendable {
  public static let limit = 4000
  /// How many letters before the cursor to take away.
  public var erased: Int
  public var text: String
  public init(erased: Int = 0, text: String) { (self.erased, self.text) = (erased, text) }
  /// From what the keyboard had written to what it has now. Nil when that is the same.
  public init?(from old: String, to new: String) {
    let same = zip(old, new).prefix { $0 == $1 }.count
    self.init(erased: old.count - same, text: String(new.dropFirst(same)))
    if erased == 0, text.isEmpty { return nil }
  }
  /// The lines to type, without what isn't a letter. Nil for more than anyone types at once.
  public var lines: [String]? {
    guard (0...Self.limit).contains(erased), text.count <= Self.limit else { return nil }
    return text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { line in
      String(String.UnicodeScalarView(line.unicodeScalars.filter { $0.properties.generalCategory != .control }))
    }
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
  /// What waits for a yes on the Mac's screen, or nil once nothing does. Only to a device that shows the screen.
  case asks(ScreenAsk?)
  /// The finger has hold of something, such as a window, and doesn't scroll.
  case holding
  /// Opens the password card, on the device that asked and on no other.
  case passwordBox(PasswordBox)
  case passwordSaid(UUID, [PasswordEdit])
  /// Closes the card, with why if it wasn’t typed.
  case passwordOver(UUID, String)
  case care(MacCare)
  /// For this search.
  case chats(String, [ChatLine])
  case chat(ChatPage)
  case usage(UsageReport)
  /// What it is doing itself is left out while it also sends `state`.
  case glance(Glance)
  case history(UsageHistory)
  case cost(ChatCost)
  /// The apps in the Mac's Applications folders.
  case apps([NoctalSetup.App])
  case export(ExportState)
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
  /// Knows what is typed on the phone's keyboard.
  public var takesKeys: Bool?
  /// Knows what a moving finger means.
  public var takesFingers: Bool?
  /// Can be kept awake, locked and unlocked from the phone.
  public var takesCare: Bool?
  /// Can tell on a call when they are done talking.
  public var guessesEnd: Bool?
  /// Has all of Noctal in it, and says what Claude and Codex used.
  public var tellsUsage: Bool?
  /// Knows `glance`.
  public var glances: Bool?
  /// Knows `history`, `cost`, `apps`, `show` and `export`.
  public var tellsHistory: Bool?
  /// What to send to these hardware addresses wakes it.
  public var wakes: [String]?
  public init(
    version: Int = Link.version, mac: String, hosts: [String], port: UInt16, displays: [Display], renewed: Pairing? = nil, takesPasswords: Bool? = true,
    takesKeys: Bool? = true, takesFingers: Bool? = true, takesCare: Bool? = true, guessesEnd: Bool? = true,
    tellsUsage: Bool? = true, glances: Bool? = true, tellsHistory: Bool? = true, wakes: [String]? = nil
  ) {
    (self.version, self.mac, self.hosts, self.port, self.displays) = (version, mac, hosts, port, displays)
    (self.renewed, self.takesPasswords, self.takesKeys, self.takesFingers) = (renewed, takesPasswords, takesKeys, takesFingers)
    (self.takesCare, self.guessesEnd, self.tellsUsage, self.glances, self.wakes) = (takesCare, guessesEnd, tellsUsage, glances, wakes)
    self.tellsHistory = tellsHistory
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
  /// The request without “um” and the like, once that is ready. An older Mac or phone doesn't know it.
  public var clean: String?
  public var answer = ""
  public var busy = false
  public var listening = false
  public var failed = false
  public var question: Question?
  public var front = ""
  public var locked = false
  /// Kept awake.
  public var awake: Bool?
  /// Screen Recording is allowed.
  public var sees = false
  /// What Swoop is doing, next to what it was asked: a `Doing`, and that in a few words. An older Mac or
  /// phone doesn't know these.
  public var doing: String?
  public var line: String?
  /// What to suggest before anything was asked, from what they work on. Nil until the Mac has looked.
  public var ideas: [Idea]?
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
