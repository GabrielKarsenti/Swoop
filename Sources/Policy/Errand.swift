import Foundation

/// What another app asks of Swoop. `AskSwoop` hands it over inside this Mac, one line of JSON each way.
public struct Errand: Codable, Equatable, Sendable {
  /// `find` only asks what the person saved. Nothing happens on the Mac for that.
  public enum Kind: String, Codable, Sendable { case start, look, answer, stop, find }
  public var kind: Kind
  /// The request it is about. A new one gets its own from Swoop.
  public var id: UUID?
  public var text: String
  /// What the app calls itself.
  public var app: String
  public init(_ kind: Kind, id: UUID? = nil, text: String = "", app: String = "") {
    self.kind = kind
    self.id = id
    self.text = text
    self.app = app
  }
}

/// How a request from another app stands.
public struct Report: Codable, Equatable, Sendable {
  public enum State: String, Codable, Sendable {
    case working
    /// Swoop needs to know something to go on.
    case asking
    /// The next step waits for the user's yes.
    case approval
    case done, failed
    /// The user stopped it.
    case stopped
    /// It never began.
    case refused
  }
  public var id: UUID?
  public var state: State
  public var text: String
  public init(_ state: State, _ text: String, id: UUID? = nil) {
    self.state = state
    self.text = text
    self.id = id
  }
  public var isOver: Bool { [.done, .failed, .stopped, .refused].contains(state) }

  /// What the other app reads.
  public var words: String {
    let name = id?.uuidString ?? ""
    switch self.state {
    case .working:
      return "Swoop is still working on it: " + text + "\nCall swoop_check with id " + name + " to wait for the result."
    case .asking:
      return "Swoop has a question: " + text
        + "\nIf your user already told you the answer, call swoop_answer with id " + name
        + ". Otherwise ask them. They can also answer in Swoop’s bar. Then call swoop_check."
    case .approval:
      return "Swoop is waiting for your user’s own yes: " + text
        + "\nYou can’t give it. Tell them now to press the button in Swoop’s box on the Mac or on their phone, because it runs out after 45 seconds, then call swoop_check with id " + name + "."
    case .done: return text.isEmpty ? "Done." : text
    case .failed: return "Swoop couldn’t finish: " + text
    case .stopped: return "The user stopped this in Swoop. Don’t try it again unless they ask you to." + (text.isEmpty ? "" : " " + text)
    case .refused: return text
    }
  }
}

/// The socket between `AskSwoop` and Swoop. It is a file only this user can open, so nothing on the
/// network can reach it.
public enum Doorstep {
  public static let name = "ask.sock"
  /// More than a request can hold, and little enough to read in one go.
  static let limit = 64 * 1024
  public struct Trouble: Error { public let code: Int32 }

  /// The home folder's address has to fit in the 104 bytes macOS allows.
  static func address(_ path: String) -> sockaddr_un? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    return address
  }
  private static func with<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    var address = address
    return withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
  }
  /// Nobody waits forever for the other side.
  public static func limitWait(_ socket: Int32, _ seconds: Int) {
    var time = timeval(tv_sec: seconds, tv_usec: 0)
    for option in [SO_RCVTIMEO, SO_SNDTIMEO] { setsockopt(socket, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size)) }
    var on: Int32 = 1
    setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
  }
  public static func read(_ socket: Int32) -> Data? {
    var data = Data()
    var piece = [UInt8](repeating: 0, count: 4096)
    while data.count <= limit {
      let count = Darwin.read(socket, &piece, piece.count)
      if count < 0, errno == EINTR { continue }
      guard count > 0 else { return nil }
      if let end = piece[..<count].firstIndex(of: 10) { return data + piece[..<end] }
      data += piece[..<count]
    }
    return nil
  }
  @discardableResult
  public static func write(_ data: Data, to socket: Int32) -> Bool {
    let line = Array(data + [10])
    var sent = 0
    while sent < line.count {
      let count = line[sent...].withUnsafeBytes { Darwin.write(socket, $0.baseAddress, $0.count) }
      if count < 0, errno == EINTR { continue }
      guard count > 0 else { return false }
      sent += count
    }
    return true
  }
  /// Waits at `path` for others. Only this user can open the file.
  public static func open(_ path: String) throws -> Int32 {
    guard let address = address(path) else { throw Trouble(code: ENAMETOOLONG) }
    let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard socket >= 0 else { throw Trouble(code: errno) }
    // One is left behind when Swoop didn't quit by itself.
    unlink(path)
    let old = umask(0o177)
    let bound = with(address) { bind(socket, $0, $1) }
    let code = errno
    umask(old)
    guard bound == 0, chmod(path, 0o600) == 0, listen(socket, 8) == 0 else {
      close(socket)
      throw Trouble(code: bound == 0 ? errno : code)
    }
    return socket
  }
  /// Whether the other side runs as this user.
  public static func isOurs(_ socket: Int32) -> Bool {
    var (user, group) = (uid_t.max, gid_t.max)
    return getpeereid(socket, &user, &group) == 0 && user == getuid()
  }
  /// Hand one errand to Swoop and get its report.
  public static func ask(_ errand: Errand, at path: String) throws -> Report {
    guard let address = address(path) else { throw Trouble(code: ENAMETOOLONG) }
    let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard socket >= 0 else { throw Trouble(code: errno) }
    defer { close(socket) }
    limitWait(socket, 10)
    guard with(address, { connect(socket, $0, $1) }) == 0 else { throw Trouble(code: errno) }
    guard isOurs(socket), write(try JSONEncoder().encode(errand), to: socket), let answer = read(socket) else {
      throw Trouble(code: EIO)
    }
    return try JSONDecoder().decode(Report.self, from: answer)
  }
}
