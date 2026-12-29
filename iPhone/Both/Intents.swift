import ActivityKit
import AppIntents
import WidgetKit

/// Where a widget, a control or a notification leads to in the app.
enum Place: String {
  case home, ask, mac, limits, chats
  var link: URL { URL(string: "swoop://open/" + rawValue)! }
  /// Only finds its way in the app. A link can't start or change anything, because any app can open one.
  init?(link: URL) {
    guard link.scheme == "swoop", link.host() == "open", let place = Place(rawValue: link.lastPathComponent) else { return nil }
    self = place
  }
}

/// What every button outside the app does: it asks the Mac, and shows how things are then.
enum Remote {
  static func tell(_ message: PhoneMessage) async throws {
    let new: Glance
    do { new = try await Courier.shared.tell(message) } catch let error as Trouble { throw error } catch { throw Trouble(error.localizedDescription) }
    #if !WIDGETS
      // Before anything else, or its next word would put back how things were.
      await Mac.shared.saw(new)
    #endif
    Shelf.save(new)
    await Herald.take(new) { [.question, .request].contains($0.kind) }
    #if !WIDGETS
      await Activities.shared.take(new)
      await Activities.shared.settle()
    #endif
    refresh()
  }
  static func refresh() {
    WidgetCenter.shared.reloadAllTimelines()
    ControlCenter.shared.reloadAllControls()
  }
}
extension Trouble: CustomLocalizedStringResourceConvertible {
  public var localizedStringResource: LocalizedStringResource { "\(text)" }
}

/// The moon, from a widget, Control Center, Siri or a shortcut. It runs in the app, which can show the Live Activity.
struct SetNoctal: SetValueIntent, LiveActivityIntent {
  static let title: LocalizedStringResource = "Set Noctal"
  static let description = IntentDescription("Keeps your Mac awake, or lets it sleep again.")
  @Parameter(title: "Keep Awake") var value: Bool
  init() {}
  init(_ value: Bool) { self.value = value }
  func perform() async throws -> some IntentResult {
    try await Remote.tell(.noctal(value ? .on : .off))
    return .result()
  }
}
/// An hour more than now.
struct StayAwakeLonger: LiveActivityIntent {
  static let title: LocalizedStringResource = "Keep Mac Awake Longer"
  static let description = IntentDescription("Keeps your Mac awake for one more hour.")
  static let isDiscoverable = false
  func perform() async throws -> some IntentResult {
    try await Remote.tell(.longer)
    return .result()
  }
}
struct SayYes: LiveActivityIntent {
  static let title: LocalizedStringResource = "Say Yes to Swoop"
  static let isDiscoverable = false
  // Whoever holds a locked phone can't say yes for the person.
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication
  @Parameter(title: "Question") var question: String
  init() {}
  init(_ question: UUID) { self.question = question.uuidString }
  func perform() async throws -> some IntentResult {
    if let id = UUID(uuidString: question) { try await Remote.tell(.answer(id, true)) }
    return .result()
  }
}
struct SayNo: LiveActivityIntent {
  static let title: LocalizedStringResource = "Say No to Swoop"
  static let isDiscoverable = false
  @Parameter(title: "Question") var question: String
  init() {}
  init(_ question: UUID) { self.question = question.uuidString }
  func perform() async throws -> some IntentResult {
    if let id = UUID(uuidString: question) { try await Remote.tell(.answer(id, false)) }
    return .result()
  }
}
struct StopRequest: LiveActivityIntent {
  static let title: LocalizedStringResource = "Stop Swoop"
  static let isDiscoverable = false
  func perform() async throws -> some IntentResult {
    try await Remote.tell(.stop)
    return .result()
  }
}
/// Looks at the Mac again. The widget it is on is drawn anew after it.
struct LookAgain: AppIntent {
  static let title: LocalizedStringResource = "Look at Mac Again"
  static let isDiscoverable = false
  func perform() async throws -> some IntentResult {
    if let new = try? await Courier.shared.look() { Shelf.save(new) }
    return .result()
  }
}

/// For the Action button, Siri, Shortcuts, Control Center and the widgets.
/// The name is from when this was a call. An Action button or a shortcut that uses it knows it by that.
struct CallMac: AppIntent {
  static let title: LocalizedStringResource = "Talk to Swoop"
  static let description = IntentDescription("Opens Swoop and listens, so you can tell your Mac what to do.")
  static let supportedModes: IntentModes = .foreground
  @MainActor
  func perform() async throws -> some IntentResult {
    #if !WIDGETS
      Mac.shared.startTalking()
    #endif
    return .result()
  }
}
struct AskSwoop: AppIntent {
  static let title: LocalizedStringResource = "Ask Swoop"
  static let description = IntentDescription("Opens Swoop, ready to type what your Mac should do.")
  static let supportedModes: IntentModes = .foreground
  @MainActor
  func perform() async throws -> some IntentResult {
    #if !WIDGETS
      Mac.shared.goes = .ask
    #endif
    return .result()
  }
}
