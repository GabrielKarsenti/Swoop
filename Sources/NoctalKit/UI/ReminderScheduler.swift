import Foundation

/// One `Timer` at endsAt − 5 min that says there are "5 minutes left".
/// Rescheduled on extend, cancelled on end.
@MainActor
final class ReminderScheduler {
    static let lead: TimeInterval = 5 * 60

    private let notifier: any Notifying
    private var timer: Timer?
    private(set) var scheduledFor: Date?

    init(notifier: any Notifying) { self.notifier = notifier }

    /// Keep the timer in step with the session deadline.
    func sync(endsAt: Date?) {
        guard let endsAt else {
            cancel()
            return
        }
        let fireAt = endsAt.addingTimeInterval(-Self.lead)
        if scheduledFor == fireAt { return }
        timer?.invalidate()
        guard fireAt > Date() else {
            // Less than five minutes to go: nothing to remind about.
            scheduledFor = nil
            timer = nil
            return
        }
        let t = Timer(fire: fireAt, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.fire(endsAt: endsAt) }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
        scheduledFor = fireAt
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        scheduledFor = nil
    }

    private func fire(endsAt: Date) {
        scheduledFor = nil
        timer = nil
        Log.info("reminder: 5 minutes left")
        notifier.post(title: "5 minutes left",
                      body: "Sleep is restored at \(endsAt.formatted(date: .omitted, time: .shortened)). Extend from the menu bar.")
    }
}
