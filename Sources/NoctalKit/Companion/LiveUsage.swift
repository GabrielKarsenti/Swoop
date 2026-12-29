import Foundation

/// How much of each plan is left, as the person's accounts say it. Everything that wants to know shares this one,
/// so the accounts are asked once. The host does the asking, and the usage dashboard leaves what it was told.
@MainActor
final class LiveUsage {
    /// Asks, unless there is an answer from the last so many seconds already.
    typealias Collector = @MainActor (TimeInterval) async -> [AgentName: [PlanWindow]]
    static let shared = LiveUsage()

    private(set) var check: MonitorSnapshot.UsageCheck?
    private var saved: [AgentName: [PlanWindow]] = [:]
    private var told: [AgentName: [PlanWindow]] = [:]
    private var asked: Date?
    private let folder: URL
    var collect: Collector

    init(folder: URL = ChatIndex.folder, collect: @escaping Collector = { _ in [:] }) {
        self.folder = folder
        self.collect = collect
    }

    /// Opening the phone app twice in a row asks once.
    func refresh(after pause: TimeInterval = 30, now: Date = Date(), done: @escaping @MainActor () -> Void = {}) {
        guard check?.running != true, now.timeIntervalSince(asked ?? .distantPast) >= pause else { return }
        asked = now
        check = .init(running: true, failed: check?.failed ?? [])
        Task {
            told = await collect(pause)
            load()
            check = .init(running: false, failed: AgentName.allCases.filter { agent in
                !(told[agent] ?? []).contains { $0.measured >= now.addingTimeInterval(-pause) }
            })
            done()
        }
    }

    func load() {
        saved[.codex] = LocalMetrics.smallFile(folder.appending(path: "account.json")).map(Self.codex) ?? []
        saved[.claude] = LocalMetrics.smallFile(folder.appending(path: "claude-limits.json"), max: 32_768).map(Self.claude) ?? []
    }

    /// Puts the newest reading of each limit into a report.
    func apply(to snapshot: inout MonitorSnapshot) {
        let now = snapshot.captured
        for agent in AgentName.allCases {
            var report = snapshot.report(agent)
            for var reading in (saved[agent] ?? []) + (told[agent] ?? []) where reading.isValid(at: now) {
                reading.backsRule = reading.isActionable(at: now) ? true : nil
                if let index = report.windows.firstIndex(where: { $0.minutes == reading.minutes }) {
                    guard report.windows[index].measured < reading.measured else { continue }
                    report.windows[index] = reading
                } else { report.windows.append(reading) }
            }
            report.windows.sort { $0.minutes > $1.minutes }
            if agent == .codex { snapshot.codex = report } else { snapshot.claude = report }
        }
        snapshot.usageCheck = check
    }

    nonisolated static func codex(_ data: Data) -> [PlanWindow] {
        guard let record = LocalMetrics.json(data), let measured = LocalMetrics.date(record["updatedAt"]),
              let limits = record["limits"] as? [String: Any],
              let plan = (limits["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any]
                ?? limits["rateLimits"] as? [String: Any], plan["limitId"] as? String ?? "codex" == "codex" else { return [] }
        return ["primary", "secondary"].compactMap { name in
            guard let window = plan[name] as? [String: Any], let minutes = window["windowDurationMins"] as? Int else { return nil }
            return reading(minutes, window["usedPercent"], window["resetsAt"], measured)
        }
    }
    nonisolated static func claude(_ data: Data) -> [PlanWindow] {
        guard let record = LocalMetrics.json(data), let measured = LocalMetrics.date(record["updatedAt"]),
              let usage = record["usage"] as? [String: Any] else { return [] }
        return [("five_hour", 300), ("seven_day", 10_080)].compactMap { name, minutes in
            guard let window = usage[name] as? [String: Any] else { return nil }
            return reading(minutes, window["utilization"], window["resets_at"], measured)
        }
    }
    private nonisolated static func reading(_ minutes: Int, _ used: Any?, _ resets: Any?, _ measured: Date) -> PlanWindow? {
        guard minutes > 0, let used = used as? Double, (0...100).contains(used), let resets = LocalMetrics.date(resets), resets > measured,
              resets.timeIntervalSince(measured) <= Double(minutes) * 60 + 300 else { return nil }
        return PlanWindow(minutes: minutes, used: used, measured: measured, resets: resets, source: .account)
    }
}
