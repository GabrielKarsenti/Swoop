import BackgroundTasks
import SwiftUI
import UserNotifications

/// Hears what is pressed in a notification, also when iOS starts the app only for that.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    Herald.prepare()
    return true
  }
  // Not the async forms of these: they call iOS back from another thread, and iOS ends the app for that.
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    done([.banner, .list, .sound])
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    let (question, kind) = ((info["question"] as? String).flatMap(UUID.init), (info["kind"] as? String).flatMap(News.Kind.init))
    let (action, words) = (response.actionIdentifier, (response as? UNTextInputNotificationResponse)?.userText)
    nonisolated(unsafe) let done = done
    Task { @MainActor in
      await Self.press(action, words, question, kind)
      done()
    }
  }
  private static func press(_ action: String, _ words: String?, _ question: UUID?, _ kind: News.Kind?) async {
    do {
      switch (Herald.Button(rawValue: action), question) {
      case (.yes, let id?): try await Remote.tell(.answer(id, true))
      case (.no, let id?): try await Remote.tell(.answer(id, false))
      case (.words, _): if let words, !words.isEmpty { try await Remote.tell(.say(words)) }
      case (.longer, _): try await Remote.tell(.longer)
      default:
        guard action == UNNotificationDefaultActionIdentifier else { return }
        Mac.shared.goes =
          switch kind {
          case .chats: .chats
          case .limits: .limits
          case .mac: .mac
          case .question, .request, nil: .home
          }
      }
    } catch {
      let content = UNMutableNotificationContent()
      (content.title, content.body, content.sound) = (String(localized: "Your Mac didn’t get that"), error.localizedDescription, .default)
      try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "lost", content: content, trigger: nil))
    }
  }
}
extension Herald {
  /// iOS asks the person once. After that only the Settings app changes it.
  static func ask() async {
    let center = UNUserNotificationCenter.current()
    guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
    _ = try? await center.requestAuthorization(options: [.alert, .sound])
  }
}

/// iOS starts the app now and then, when it thinks that is a good time.
enum Refresh {
  static var id: String { (Bundle.main.bundleIdentifier ?? "") + ".refresh" }
  static func plan() {
    let request = BGAppRefreshTaskRequest(identifier: id)
    request.earliestBeginDate = .now + 15 * 60
    try? BGTaskScheduler.shared.submit(request)
  }
  static func run() async {
    plan()
    guard let new = try? await Courier.shared.look() else { return }
    Shelf.save(new)
    await Herald.take(new)
    await Activities.shared.take(new)
    await Activities.shared.settle()
    Remote.refresh()
  }
}

/// What may be told outside the app.
struct NoticesView: View {
  let mac: Mac
  @Environment(\.openURL) private var openURL
  @Environment(\.scenePhase) private var scenePhase
  @State private var status = UNAuthorizationStatus.notDetermined
  @State private var told = Set(News.Kind.allCases.filter(Shelf.tells))
  @State private var live = Set([Activities.Kind.requests, .awake, .details, .connection].filter(Activities.isOn))
  @State private var allowsLive = Activities.areAllowed
  private var isIsland: Bool { UIDevice.current.userInterfaceIdiom == .phone }
  var body: some View {
    SkyForm {
      if mac.isConnected, !mac.tellsGlance {
        Section { Text("Update Swoop on your Mac first. This one is too old to tell about these.") }
      }
      Section {
        switch status {
        case .denied: Button("Turn On in the Settings App") { open(UIApplication.openNotificationSettingsURLString) }
        case .notDetermined:
          Button("Allow Notifications") {
            Task {
              await Herald.ask()
              await look()
            }
          }
        default:
          tell("Swoop needs an answer", .question)
          tell("A request is done", .request)
          tell("Chats with Claude and Codex", .chats)
          tell("Limits", .limits)
          tell("Battery and Noctal", .mac)
        }
      } header: {
        Text("Notifications").foregroundStyle(Color.onSky)
      } footer: {
        Text(
          status == .denied
            ? "Notifications for Swoop are off on this device."
            : "They come at once while Swoop is open or was just used. Later, iOS decides when Swoop may look at your Mac, so news can be late. The end of Noctal and of a limit is known ahead and comes on time."
        )
        .foregroundStyle(Color.onSky)
      }
      Section {
        if allowsLive {
          show("Requests in progress", .requests)
          show("While Noctal keeps your Mac awake", .awake)
          show("Show details on the Lock Screen", .details)
          show("Stay connected until a request is done", .connection)
        } else {
          Button("Turn On in the Settings App") { open(UIApplication.openSettingsURLString) }
        }
      } header: {
        Text("Live Activities").foregroundStyle(Color.onSky)
      } footer: {
        Text(
          allowsLive
            ? "Without details, the Lock Screen says only that Swoop works or needs you. To stay connected, iOS shows a second card, and you can end it there."
            : "Live Activities for Swoop are off on this device."
        )
        .foregroundStyle(Color.onSky)
      }
      Section {
        Text("Hold a finger on the Home Screen, tap Edit, then Add Widget, and look for Swoop.")
        Text(isIsland ? "For the Lock Screen, hold a finger on it and tap Customize. For Control Center, open it and tap the plus." : "For Control Center, open it and tap the plus.")
      } header: {
        Text("Widgets and controls").foregroundStyle(Color.onSky)
      }
    }
    .navigationTitle("Outside the App")
    .navigationBarTitleDisplayMode(.inline)
    .task(id: scenePhase) { await look() }
  }
  private func look() async {
    status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    allowsLive = Activities.areAllowed
  }
  private func open(_ link: String) { if let url = URL(string: link) { openURL(url) } }
  private func tell(_ title: LocalizedStringKey, _ kind: News.Kind) -> some View {
    Toggle(title, isOn: Binding { told.contains(kind) } set: { on in
      if on { told.insert(kind) } else { told.remove(kind) }
      Shelf.tells(kind, on)
    })
  }
  private func show(_ title: LocalizedStringKey, _ kind: Activities.Kind) -> some View {
    Toggle(title, isOn: Binding { live.contains(kind) } set: { on in
      if on { live.insert(kind) } else { live.remove(kind) }
      Activities.set(kind, on)
    })
  }
}
