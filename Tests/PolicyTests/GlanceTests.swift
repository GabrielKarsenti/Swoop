import Foundation
import Testing

@testable import Policy

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func glance(_ edit: (inout Glance) -> Void = { _ in }) -> Glance {
  var new = Glance()
  (new.at, new.mac, new.battery) = (now, "Studio Mac", 80)
  edit(&new)
  return new
}
private func job(_ state: UsageReport.Job.State, _ id: String = "a") -> UsageReport.Job {
  .init(id: id, plan: .claude, title: "Plan the spring garden", state: state, updated: now, model: "opus")
}
private func news(_ old: Glance?, _ new: Glance, names: Bool = true) -> [News] { News.between(old, new, names: names) }

@Test func theFirstLookIsNoNews() {
  let busy = glance { ($0.battery, $0.jobs) = (5, [job(.waiting)]) }
  #expect(news(nil, busy).isEmpty)
  #expect(news(busy, busy).isEmpty)
  // Another Mac was paired.
  #expect(news(glance { ($0.mac, $0.state.busy) = ("Old Mac", true) }, busy).isEmpty)
}
@Test func aQuestionIsNewsOnce() {
  let question = Question(id: UUID(), title: "Send this message?", details: "Running late", place: "Messages, to Sam", yes: "Send")
  let asks = glance { ($0.state.busy, $0.state.question) = (true, question) }
  let found = news(glance { $0.state.busy = true }, asks)
  #expect(found.map(\.id) == [News.id(question)])
  #expect(found.first?.action == .yesNo)
  #expect(found.first?.body == "Messages, to Sam\nRunning late")
  // Also when the last look was put down without its words.
  #expect(news(asks.bare, asks).isEmpty)
  let open = glance { $0.state.question = Question(id: UUID(), title: "Which Sam?") }
  #expect(news(glance(), open).first?.action == .words)
}
@Test func theEndOfARequestIsNews() {
  let busy = glance { $0.state.busy = true }.bare
  #expect(news(busy, glance { $0.state.answer = "**Lunch** at `12:30`" }).map(\.body) == ["Lunch at 12:30"])
  #expect(news(busy, glance { ($0.state.failed, $0.state.status) = (true, "Messages isn’t signed in.") }).map(\.title) == ["That didn’t work"])
  // The person did that.
  #expect(news(busy, glance { $0.state.status = "Stopped" }).isEmpty)
  #expect(news(busy, glance { $0.state.status = "Cancelled. Still listening." }).isEmpty)
  // Between a yes and what follows it still goes on.
  #expect(news(glance { $0.state.question = Question(id: UUID(), title: "Send?") }, busy).isEmpty)
}
@Test func chatsTellWhenTheyNeedSomebody() {
  let works = glance { $0.jobs = [job(.working)] }
  #expect(news(works, glance { $0.jobs = [job(.waiting)] }).map(\.title) == ["Claude needs you"])
  #expect(news(works, glance { $0.jobs = [job(.finished)] }).map(\.body) == ["Plan the spring garden"])
  #expect(news(works, glance { $0.jobs = [job(.finished)] }, names: false).map(\.body) == ["A chat with Claude"])
  // One that nobody saw working, one that goes on, and one that went away.
  #expect(news(glance(), glance { $0.jobs = [job(.finished)] }).isEmpty)
  #expect(news(glance { $0.jobs = [job(.waiting)] }, works).isEmpty)
  #expect(news(works, glance()).isEmpty)
}
@Test func limitsTellOnceWhenLittleIsLeft() {
  func used(_ used: Double, _ resets: Date? = now.addingTimeInterval(3600)) -> Glance { glance { $0.windows = [.init(.claude, minutes: 300, used: used, measured: now, resets: resets)] } }
  #expect(news(used(70), used(92)).map(\.title) == ["Claude has 8% left"])
  #expect(news(used(70), used(100)).map(\.title) == ["Claude’s limit is reached"])
  #expect(news(used(92), used(95)).isEmpty)
  #expect(news(used(70), used(80)).isEmpty)
  // The last look was before it started over, so this is a new one.
  #expect(news(used(95, now.addingTimeInterval(-60)), used(92)).count == 1)
  // Known ahead, and only for somebody who waits for it.
  #expect(News.ahead(of: used(92)).map(\.at) == [now.addingTimeInterval(3600)])
  #expect(News.ahead(of: used(40)).isEmpty)
  #expect(News.ahead(of: used(92, now.addingTimeInterval(-1))).isEmpty)
}
@Test func theMacTellsAboutItsBatteryAndNoctal() {
  let low = glance { $0.battery = 18 }
  #expect(news(glance(), low).map(\.id) == ["battery"])
  #expect(news(low, glance { $0.battery = 15 }).isEmpty)
  #expect(news(glance(), glance { ($0.battery, $0.isCharging) = (18, true) }).isEmpty)
  let ends = glance { $0.rule = AwakeRule(until: now.addingTimeInterval(3600)) }
  #expect(news(ends, glance()).map(\.id) == ["noctal"])
  #expect(news(glance { $0.rule = AwakeRule() }, glance()).isEmpty)
  let ahead = News.ahead(of: ends)
  #expect(ahead.map(\.at) == [now.addingTimeInterval(3300)])
  #expect(ahead.first?.action == .longer)
  #expect(News.ahead(of: glance { $0.rule = AwakeRule(until: now.addingTimeInterval(240)) }).isEmpty)
}
@Test func noWordsLieOnThePhone() throws {
  let full = glance {
    ($0.jobs, $0.state.busy, $0.state.request, $0.state.answer, $0.state.line) = ([job(.working)], true, "Secret request", "Secret answer", "Secret line")
    $0.state.question = Question(id: UUID(), title: "Secret title", details: "Secret details", place: "Secret place", yes: "Send")
    $0.state.ideas = [Idea(symbol: "clock", text: "Secret idea")]
  }
  let text = String(decoding: try JSONEncoder().encode(full.bare), as: UTF8.self)
  #expect(!text.contains("Secret") && !text.contains("spring") && !text.contains("opus"))
  #expect(full.bare.works && full.bare.jobs.count == 1)
}
@Test func aGlanceGoesOverTheWire() throws {
  let new = glance { $0.rule = AwakeRule(whenDone: true) }
  #expect(try Packet(MacMessage.glance(new)).fromMac == .glance(new))
  #expect(try Packet(PhoneMessage.glance(true)).fromPhone == .glance(true))
  #expect(try Packet(PhoneMessage.longer).fromPhone == .longer)
  #expect(new.isSame(as: glance { ($0.at, $0.rule) = (now.addingTimeInterval(9), AwakeRule(whenDone: true)) }))
  #expect(!new.isSame(as: nil))
}

@Test func oneMoreHour() {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let hour: TimeInterval = 3600
  // From its end, from now when it has none or is off, and never from a time that is over.
  #expect(AwakeRule.longer(AwakeRule(until: now + 600), at: now).until == now + 600 + hour)
  #expect(AwakeRule.longer(nil, at: now) == AwakeRule(until: now + hour))
  #expect(AwakeRule.longer(AwakeRule(until: now - 600), at: now).until == now + hour)
  var chats = AwakeRule()
  chats.whenDone = true
  #expect(AwakeRule.longer(chats, at: now).until == now + hour && AwakeRule.longer(chats, at: now).whenDone)
}
