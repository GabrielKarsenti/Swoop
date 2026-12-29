import Foundation
import Network
import Security

/// What one iPhone and one Mac share. Whoever holds the secret can control the Mac,
/// so it only lives in the two keychains, and in a code that works once.
public struct Pairing: Codable, Equatable, Sendable {
  public static let service = "_swoop-link._tcp"
  public static let port: UInt16 = 47_623
  /// How long an unused code can pair a phone.
  public static let patience: TimeInterval = 600

  /// Random. The only thing announced on the network.
  public var name: String
  public var secret: Data
  /// The Mac’s name, for showing on the phone.
  public var mac: String
  /// Addresses to try besides the local network, such as a Tailscale one.
  public var hosts: [String]
  public var port: UInt16
  /// The Mac’s hardware addresses, to wake it with. Not in the code.
  public var wakes: [String]?

  public init(name: String, secret: Data, mac: String, hosts: [String] = [], port: UInt16 = Self.port) {
    (self.name, self.secret, self.mac, self.hosts, self.port) = (name, secret, mac, hosts, port)
  }

  public static func fresh(mac: String, hosts: [String] = [], port: UInt16 = Self.port) -> Pairing {
    Pairing(
      name: random(6).map { String(format: "%02x", $0) }.joined(), secret: random(32), mac: mac,
      hosts: hosts, port: port)
  }

  /// The same Mac with a secret that was never shown on a screen.
  public func renewed() -> Pairing {
    var next = self
    next.secret = Self.random(32)
    return next
  }

  static func random(_ count: Int) -> Data {
    var generator = SystemRandomNumberGenerator()
    return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
  }

  // MARK: The code

  /// What the QR code holds. The iPhone’s Camera opens it in Swoop.
  public var link: URL? {
    guard let data = try? JSONEncoder().encode(self) else { return nil }
    let code = data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return URL(string: "swoop://pair?code=" + code)
  }

  /// Reads a code from a link, or from text with the link in it.
  public init?(link text: String) {
    guard let start = text.range(of: "swoop://pair?code=") else { return nil }
    var code = text[start.upperBound...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
      .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    code += String(repeating: "=", count: (4 - code.count % 4) % 4)
    guard code.count < 4_000, let data = Data(base64Encoded: code),
      let pairing = try? JSONDecoder().decode(Pairing.self, from: data), pairing.usable
    else { return nil }
    self = pairing
  }

  var usable: Bool {
    secret.count == 32 && (4...40).contains(name.count) && name.allSatisfy { $0.isHexDigit }
      && mac.count <= 80 && hosts.count <= 8 && hosts.allSatisfy { !$0.isEmpty && $0.count <= 255 } && port > 0
  }

  // MARK: The connection

  /// TLS with the shared secret. Both sides have to know it, and each connection gets
  /// its own keys, so an old recording can’t be opened with a secret found later.
  public func parameters() -> NWParameters {
    let tls = NWProtocolTLS.Options()
    let options = tls.securityProtocolOptions
    let key = secret.withUnsafeBytes { DispatchData(bytes: $0) }
    let identity = Data(name.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
    sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, identity as __DispatchData)
    // TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256
    if let suite = tls_ciphersuite_t(rawValue: 0xCCAC) {
      sec_protocol_options_append_tls_ciphersuite(options, suite)
    }
    sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.connectionTimeout = 8
    tcp.enableKeepalive = true
    tcp.keepaliveIdle = 5
    tcp.keepaliveInterval = 3
    tcp.keepaliveCount = 3
    return NWParameters(tls: tls, tcp: tcp)
  }
}

/// An IPv4 address of this device that a phone could reach.
public enum Addresses {
  /// Tailscale’s own range first, then the local network.
  public static func ordered(_ all: [String]) -> [String] {
    let usable = all.filter { address in
      let parts = address.split(separator: ".").compactMap { Int($0) }
      return parts.count == 4 && parts[0] != 127 && !(parts[0] == 169 && parts[1] == 254)
    }
    return Array((usable.filter(isTailscale) + usable.filter { !isTailscale($0) }).prefix(6))
  }

  public static func isTailscale(_ address: String) -> Bool {
    let parts = address.split(separator: ".").compactMap { Int($0) }
    return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
  }

  public static func current() -> [String] { ordered(all().map(\.host)) }
  #if os(macOS)
    /// The hardware addresses of this Mac's own network ports that are in use, for `MagicPacket`.
    public static func hardware() -> [String] {
      let used = Set(all().map(\.name).filter { $0.hasPrefix("en") })
      var list: UnsafeMutablePointer<ifaddrs>?
      guard getifaddrs(&list) == 0 else { return [] }
      defer { freeifaddrs(list) }
      var found = [String]()
      var next = list
      while let item = next?.pointee {
        next = item.ifa_next
        guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK), used.contains(String(cString: item.ifa_name)) else { continue }
        let bytes = address.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { link in
          let start = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data)! + Int(link.pointee.sdl_nlen)
          return Array(UnsafeRawBufferPointer(start: UnsafeRawPointer(link) + start, count: Int(link.pointee.sdl_alen)))
        }
        if bytes.count == 6 { found.append(bytes.map { String(format: "%02x", $0) }.joined(separator: ":")) }
      }
      return Array(found.prefix(4))
    }
  #endif
  /// Every IPv4 address in use, with the name of what it belongs to, such as “en0”.
  static func all() -> [(name: String, host: String)] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }
    var found = [(name: String, host: String)]()
    var next = list
    while let item = next?.pointee {
      next = item.ifa_next
      guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
        item.ifa_flags & UInt32(IFF_UP) != 0
      else { continue }
      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
      else { continue }
      found.append((String(cString: item.ifa_name), String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)))
    }
    return found
  }
}
