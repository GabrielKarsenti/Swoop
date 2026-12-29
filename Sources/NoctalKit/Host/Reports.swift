import Foundation
import Policy

/// What Swoop's own pages and the phone show about Claude and Codex.
extension NoctalHost {
    // MARK: Usage

    static func windows(_ told: [(limit: PlanLimit, at: Date)]) -> [AgentName: [PlanWindow]] {
        Dictionary(grouping: told) { $0.limit.plan == .codex ? AgentName.codex : .claude }.mapValues { all in
            all.map { PlanWindow(minutes: $0.limit.isWeek ? 10_080 : 300, used: Double($0.limit.used), measured: $0.at, resets: $0.limit.resets, source: .account) }
        }
    }

    /// Asks the accounts, unless they answered in the last so many seconds. `done` is called once they did.
    public func askAboutUsage(after pause: TimeInterval, done: @escaping @MainActor () -> Void) {
        LiveUsage.shared.refresh(after: pause, done: done)
    }
    /// How much is used and by what, from what this Mac knows without asking anyone.
    public func usage() async -> UsageReport {
        let snapshot = await reading(titles: true)
        var ids = [String: String]()
        for job in snapshot.allJobs { ids[job.id] = await MacMonitor.shared.chatID(for: job.id) }
        let report = Self.report(snapshot, ids: ids, trail: trail)
        return report
    }
    private func reading(titles: Bool) async -> MonitorSnapshot {
        LiveUsage.shared.load()
        var snapshot = await MacMonitor.shared.read(rule: PhoneControls(manager: manager, defaults: preferences).rule, includeTitles: titles)
        LiveUsage.shared.apply(to: &snapshot)
        return snapshot
    }
    static func report(_ snapshot: MonitorSnapshot, ids: [String: String], trail: UsageTrail) -> UsageReport {
        var report = UsageReport()
        report.at = snapshot.captured
        for agent in AgentName.allCases {
            let plan: AwakeRule.Plan = agent == .codex ? .codex : .claude
            let mine = snapshot.report(agent)
            report.windows += mine.windows.filter { $0.isValid(at: snapshot.captured) }.map {
                .init(plan, minutes: $0.minutes, used: $0.used, measured: $0.measured, resets: $0.resets, source: $0.source.caption)
            }
            report.jobs += mine.jobs.map {
                .init(id: ids[$0.id] ?? $0.id, plan: plan, title: $0.title, state: .init($0.state), updated: $0.updated, started: $0.started, model: $0.model,
                      tokens: $0.tokens, isPartial: $0.partial)
            }
        }
        trail.add(report.windows)
        report.trail = trail.points(at: snapshot.captured)
        report.isChecking = snapshot.usageCheck?.running == true
        // A plan that this Mac knows nothing about isn't in use here, so its silence is no news.
        let silent = (snapshot.usageCheck?.failed ?? []).filter { !snapshot.report($0).windows.isEmpty || !snapshot.report($0).jobs.isEmpty }
        if !report.isChecking, !silent.isEmpty {
            report.trouble = "\(silent.map(\.rawValue).joined(separator: " and ")) didn’t answer just now, so \(silent.count > 1 ? "their" : "its") numbers may be older."
        }
        return report
    }
    /// Now and then, so the phone's chart also covers the hours when nobody looked. Only reads files on this Mac.
    func record() {
        guard isFollowed else { return }
        Task { trail.add(Self.report(await reading(titles: false), ids: [:], trail: trail).windows) }
    }

    // MARK: Chats

    /// The chats from the web that were imported on this Mac. Swoop finds the others itself.
    public nonisolated func webChats(_ search: String = "", limit: Int = 40) async -> [ChatLine] {
        guard let all = try? await ChatIndex().list() else { return [] }
        return Array(Self.webLines(all, search).prefix(limit))
    }
    nonisolated static func webLines(_ all: [ChatItem], _ search: String) -> [ChatLine] {
        let words = search.split(whereSeparator: \.isWhitespace).map(String.init)
        return all.filter { chat in !chat.agent.hasTranscript && words.allSatisfy { chat.title.localizedStandardContains($0) } }
            .sorted { $0.updated > $1.updated }
            .map {
                ChatLine(id: $0.id, plan: $0.agent == .chatgpt ? .codex : .claude, title: $0.title, folder: "", updated: $0.date,
                         isArchived: $0.archived ? true : nil, web: $0.agent.name)
            }
    }
    /// What was written about this chat before, if anything.
    public func catchUp(_ id: String) -> ChatPage.CatchUp? { ChatSummaries.shared.all[id].map(Self.catchUp) }
    /// Where this chat stands, written by Apple's model on this Mac, or why there is nothing.
    public func writeCatchUp(_ id: String) async -> (ChatPage.CatchUp?, problem: String) {
        let reply = await Self.chats.write(id)
        return (reply.summary == nil ? nil : catchUp(id), reply.problem ?? "")
    }
    private static let chats = PhoneChats()
    private static func catchUp(_ summary: ChatSummary) -> ChatPage.CatchUp {
        .init(done: summary.happened, now: summary.now, next: ChatSummaryText.asks(summary.next) ? summary.next : "", written: summary.made)
    }
}

private extension UsageReport.Job.State {
    init(_ state: WorkItem.State) {
        switch state {
        case .working: self = .working
        case .waiting: self = .waiting
        case .finished: self = .finished
        case .interrupted: self = .stopped
        case .unknown: self = .unknown
        }
    }
}

/// What was left of each week's limit, for the last seven days. It is on the Mac, so every phone shows the same.
@MainActor
final class UsageTrail {
    private var all: [UsageReport.Point]
    private let file: URL?
    private static let length: TimeInterval = 7 * 86_400
    private static func quarter(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / 900) }

    init(_ file: URL?) {
        self.file = file
        all = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([UsageReport.Point].self, from: $0) } ?? []
    }
    func points(at now: Date = Date()) -> [UsageReport.Point] { all.filter { $0.at >= now.addingTimeInterval(-Self.length) } }

    /// Keeps the newest reading of every quarter of an hour. Where nothing was used, the first and the last one are enough.
    func add(_ windows: [UsageReport.Window], now: Date = Date()) {
        var new = all.filter { $0.at >= now.addingTimeInterval(-Self.length) }
        for window in windows where window.isWeek && window.measured <= now.addingTimeInterval(120) {
            let point = UsageReport.Point(window.plan, at: window.measured, left: window.left)
            let mine = new.indices.filter { new[$0].plan == window.plan }
            if let last = mine.last {
                guard point.at > new[last].at else { continue }
                let isSoon = Self.quarter(point.at) == Self.quarter(new[last].at)
                let isFlat = mine.dropLast().last.map { new[$0].left == new[last].left && new[last].left == point.left } == true
                if isSoon || isFlat { new.remove(at: last) }
            }
            new.append(point)
        }
        new.sort { $0.at < $1.at }
        guard new != all else { return }
        all = new
        guard let file, let data = try? JSONEncoder().encode(all) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
