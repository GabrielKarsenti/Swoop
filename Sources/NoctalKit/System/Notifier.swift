import Foundation

/// Tells the person something. The host shows it, so there is one place for news.
protocol Notifying: Sendable {
    func post(title: String, body: String)
}

/// Records posts; for tests and for SessionManager's default.
final class RecordingNotifier: Notifying, @unchecked Sendable {
    private let lock = NSLock()
    private var _posts: [(title: String, body: String)] = []
    var posts: [(title: String, body: String)] { lock.withLock { _posts } }
    func post(title: String, body: String) { lock.withLock { _posts.append((title, body)) } }
}
