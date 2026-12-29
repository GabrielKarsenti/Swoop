import Foundation
import Policy

/// Swoop's window, its voice and its phone app say what ends a session with an `AwakeRule` or a `NoctalRule`.
/// The engine goes by a `StopPolicy`, which also has parts that those don't show.
extension StopPolicy {
    /// Without a time that is over.
    func current(at now: Date) -> StopPolicy {
        var new = self
        if case .endTime(let end) = timing, end <= now { new.timing = nil }
        return new
    }

    /// Changes only what the person changed.
    func changed(from old: NoctalRule, to new: NoctalRule, at now: Date) -> StopPolicy {
        var next = self
        if (old.ends.until, old.minutes) != (new.ends.until, new.minutes) {
            next.timing = new.minutes.map { .duration(minutes: $0) } ?? new.ends.until.map { .endTime($0) }
        }
        if (old.ends.whenDone, old.quiet) != (new.ends.whenDone, new.quiet) {
            let quiet = min(NoctalRule.quietTimes.upperBound, max(NoctalRule.quietTimes.lowerBound, new.quiet ?? NoctalRule.usualQuiet))
            next.idleSeconds = new.ends.whenDone ? quiet : nil
        }
        func low(_ rule: NoctalRule, _ plan: AwakeRule.Plan) -> AwakeRule.Low? { rule.ends.low.first { $0.plan == plan } }
        if low(old, .codex) != low(new, .codex) { next.codex = low(new, .codex).map(Threshold.init) }
        if low(old, .claude) != low(new, .claude) { next.claude = low(new, .claude).map(Threshold.init) }
        if old.ends.thenSleep != new.ends.thenSleep { next.thenSleep = new.ends.thenSleep ? true : nil }
        return next.current(at: now)
    }

    init(_ rule: AwakeRule, at now: Date) {
        self = StopPolicy().changed(from: NoctalRule(), to: NoctalRule(rule), at: now)
    }
}

extension StopPolicy.Threshold {
    init(_ low: AwakeRule.Low) { self.init(remaining: min(99, max(0, low.left)), window: low.isWeek ? 10_080 : 300) }
    func low(_ plan: AwakeRule.Plan) -> AwakeRule.Low { .init(plan, isWeek: window != 300, left: remaining) }
}

extension MacRule {
    func seen(at now: Date) -> NoctalRule {
        let policy = selectedPolicy.current(at: now)
        var rule = NoctalRule(AwakeRule(
            whenDone: policy.idleSeconds != nil, low: [policy.claude?.low(.claude), policy.codex?.low(.codex)].compactMap { $0 },
            thenSleep: policy.thenSleep == true))
        if let quiet = policy.idleSeconds, quiet != NoctalRule.usualQuiet { rule.quiet = quiet }
        switch policy.timing {
        case .duration(let minutes): if enabled, let leaseEnd { rule.ends.until = leaseEnd } else { rule.minutes = minutes }
        case .endTime(let end): rule.ends.until = end
        case nil: break
        }
        return rule
    }
}
