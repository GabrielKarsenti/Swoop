import Foundation
import UserNotifications

/// Tells the person what is new on the Mac. The app does it while it runs, and a widget does it when iOS lets that look.
enum Herald {
  /// The buttons of a notification.
  enum Button: String { case yes, no, words, longer }
  private static let ahead = "ahead "

  static func prepare() {
    func button(_ button: Button, _ title: String, _ options: UNNotificationActionOptions = []) -> UNNotificationAction {
      UNNotificationAction(identifier: button.rawValue, title: title, options: options)
    }
    let words = UNTextInputNotificationAction(
      identifier: Button.words.rawValue, title: String(localized: "Answer"), options: .authenticationRequired, textInputButtonTitle: String(localized: "Send"),
      textInputPlaceholder: String(localized: "Your answer"))
    let buttons: [News.Action: [UNNotificationAction]] = [
      // Whoever holds a locked phone can't say yes for the person.
      .yesNo: [button(.yes, String(localized: "Yes"), .authenticationRequired), button(.no, String(localized: "No"))],
      .words: [words],
      .longer: [button(.longer, String(localized: "One More Hour"))],
    ]
    UNUserNotificationCenter.current().setNotificationCategories(
      Set(buttons.map { UNNotificationCategory(identifier: $0.key.rawValue, actions: $0.value, intentIdentifiers: []) }))
  }

  /// Compares with what was told last, and tells the rest. Without `isQuiet` for what the person sees anyway.
  static func take(_ new: Glance, isQuiet: @Sendable (News) -> Bool = { _ in false }) async {
    let old = Shelf.load(.told)
    Shelf.save(new, as: .told)
    let center = UNUserNotificationCenter.current()
    for news in News.between(old, new, names: Shelf.showsTitles) where Shelf.tells(news.kind) && !isQuiet(news) { try? await center.add(request(news)) }
    // Answered somewhere else, so nothing is left to press.
    let open = new.state.question.map(News.id)
    let over = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix("question ") && $0 != open }
    center.removeDeliveredNotifications(withIdentifiers: over)

    let known = News.ahead(of: new).filter { Shelf.tells($0.kind) }
    let gone = await center.pendingNotificationRequests().map(\.identifier).filter { id in id.hasPrefix(ahead) && !known.contains { ahead + $0.id == id } }
    center.removePendingNotificationRequests(withIdentifiers: gone)
    for news in known { try? await center.add(request(news)) }
  }
  /// One thing by itself.
  static func tell(_ news: News) async {
    guard Shelf.tells(news.kind) else { return }
    try? await UNUserNotificationCenter.current().add(request(news))
  }
  static func forget() {
    UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
  }
  /// The person sees it in the app now.
  static func clear() async {
    let center = UNUserNotificationCenter.current()
    let seen = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix("question ") || $0 == "request" }
    center.removeDeliveredNotifications(withIdentifiers: seen)
  }

  private static func request(_ news: News) -> UNNotificationRequest {
    let content = UNMutableNotificationContent()
    (content.title, content.body, content.sound) = (news.title, news.body, .default)
    content.categoryIdentifier = news.action.rawValue
    content.threadIdentifier = news.kind.rawValue
    var info = ["kind": news.kind.rawValue]
    info["question"] = news.question?.id.uuidString
    content.userInfo = info
    let isUrgent = news.kind == .question
    content.relevanceScore = isUrgent ? 1 : 0.5
    guard let at = news.at else { return UNNotificationRequest(identifier: news.id, content: content, trigger: nil) }
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, at.timeIntervalSinceNow), repeats: false)
    return UNNotificationRequest(identifier: ahead + news.id, content: content, trigger: trigger)
  }
}
