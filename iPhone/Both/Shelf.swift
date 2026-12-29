import Foundation
import WidgetKit

/// What the app and its widgets both can read: how the Mac was last, and what the person chose.
enum Shelf {
  /// The name of the container. Nil when this copy was signed without one.
  static let group: String? = {
    guard let name = Bundle.main.object(forInfoDictionaryKey: "SwoopGroup") as? String,
      FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) != nil
    else { return nil }
    return name
  }()
  /// Safe to use from anywhere, as Apple says for UserDefaults.
  nonisolated(unsafe) static let defaults = group.flatMap(UserDefaults.init(suiteName:)) ?? .standard
  enum Page: String {
    /// How the Mac was when it last said so, for the widgets.
    case glance = "Glance"
    /// The one that the person was told about last. What differs from it is news.
    case told = "Told"
    fileprivate var place: URL {
      (Shelf.group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) } ?? .applicationSupportDirectory)
        .appending(path: rawValue + ".json")
    }
  }

  static func load(_ page: Page = .glance) -> Glance? {
    (try? Data(contentsOf: page.place)).flatMap { try? JSONDecoder().decode(Glance.self, from: $0) }
  }
  /// Without a word of what was asked, answered or called. Widgets on the Lock Screen have to read it while the phone is locked.
  static func save(_ glance: Glance, as page: Page = .glance) {
    var place = page.place
    try? FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(glance.bare),
      (try? data.write(to: place, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    else { return }
    var local = URLResourceValues()
    local.isExcludedFromBackup = true
    try? place.setResourceValues(local)
  }
  static func forget() {
    for page in [Page.glance, .told] { try? FileManager.default.removeItem(at: page.place) }
    for key in ["glances", "device", "misses", "shown"] { defaults.removeObject(forKey: key) }
  }

  /// Swoop on the Mac is new enough to be asked by a widget.
  static var glances: Bool {
    get { defaults.bool(forKey: "glances") }
    set { defaults.set(newValue, forKey: "glances") }
  }
  /// How the Mac knows this iPhone or iPad. The app writes it down for the widgets.
  static var device: Device? {
    get { defaults.data(forKey: "device").flatMap { try? JSONDecoder().decode(Device.self, from: $0) } }
    set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "device") }
  }
  /// Whether to tell about it.
  static func tells(_ kind: News.Kind) -> Bool { defaults.object(forKey: "news " + kind.rawValue) as? Bool ?? true }
  static func tells(_ kind: News.Kind, _ on: Bool) { defaults.set(on, forKey: "news " + kind.rawValue) }
  /// The names of chats may be shown.
  static var showsTitles: Bool {
    get { defaults.object(forKey: "showsTitles") as? Bool ?? UserDefaults.standard.object(forKey: "showsTitles") as? Bool ?? true }
    set { defaults.set(newValue, forKey: "showsTitles") }
  }
  /// How often in a row a widget didn't reach the Mac, or found it asleep.
  static var misses: Int {
    get { defaults.integer(forKey: "misses") }
    set { defaults.set(newValue, forKey: "misses") }
  }
}

/// Asks the Mac one thing over a connection of its own and leaves again. For whoever isn't the app on screen.
actor Courier {
  static let shared = Courier()
  private var asking: Task<Glance, any Error>?

  /// How things are now. Several widgets that ask at once share one answer. A Mac that sleeps isn't woken up for it.
  func look() async throws -> Glance {
    if let asking { return try await asking.value }
    let task = Task { try await Self.ask(nil, wakes: false) }
    asking = task
    defer { asking = nil }
    do {
      let new = try await task.value
      Shelf.misses = new.isAsleep ? Shelf.misses + 1 : 0
      return new
    } catch {
      Shelf.misses += 1
      throw error
    }
  }
  /// Has the Mac do something, and comes back with how things are then.
  func tell(_ message: PhoneMessage) async throws -> Glance { try await Self.ask(message, wakes: true) }

  private static func ask(_ message: PhoneMessage?, wakes: Bool) async throws -> Glance {
    guard let pairing = Keychain.load(), let device = Shelf.device else { throw Trouble(String(localized: "Open Swoop and pair your Mac first.")) }
    guard Shelf.glances else { throw Trouble(String(localized: "Update Swoop on your Mac, then open Swoop here once.")) }
    return try await withThrowingTaskGroup(of: Glance.self) { group in
      group.addTask {
        let (wire, _) = try await Wire.connect(pairing, .glance, as: device, wakes: wakes)
        defer { wire.close() }
        wire.send(message ?? .glance(false))
        return try await withTaskCancellationHandler {
          for try await packet in wire.packets {
            switch packet.fromMac {
            case .glance(let glance): return glance
            case .trouble(let text): throw Trouble(text)
            default: continue
            }
          }
          throw Wire.Failure.closed
        } onCancel: {
          wire.close()
        }
      }
      // iOS gives a widget and a button in a notification only this long.
      group.addTask {
        try await Task.sleep(for: .seconds(18))
        throw Wire.Failure.unreachable
      }
      defer { group.cancelAll() }
      return try await group.next()!
    }
  }
}
