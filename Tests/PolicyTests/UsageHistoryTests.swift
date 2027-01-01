import Foundation
import Testing
@testable import Policy

/// 2026-11-12, three in the afternoon in New York.
private let now = Date(timeIntervalSince1970: 1_794_513_600)
private func example() -> UsageHistory {
  var new = UsageHistory()
  new.at = now
  new.days = ["2026-07-01", "2026-11-09", "2026-11-12"]
  new.models = ["gpt-5.5", "claude-opus-5-6"]
  new.tools = [.init(name: "exec", family: "Terminal"), .init(name: "Edit", family: "Files")]
  new.chats = [
    .init(id: "a", plan: .codex, title: "=Timer", project: "Clock", updated: now, model: "gpt-5.5"),
    .init(id: "b", plan: .codex, title: "Say \"hi\", twice", project: "", updated: now),
    .init(id: "gone", plan: .codex, title: "Gone", project: "Clock", updated: now, isMissing: true),
    .init(id: "c", plan: .claude, title: "Garden", project: "Beds", updated: now, model: "claude-opus-5-6"),
  ]
  new.used = [
    .init(chat: 0, day: 0, model: 0, total: 1000, input: 900, cached: 100, output: 100, responses: 3),
    .init(chat: 0, day: 1, model: 0, total: 50, input: 40, cached: 60, output: 10, reasoning: 5),
    .init(chat: 1, day: 2, model: 0, total: 70, input: 50, cached: 20, output: 20, responses: 2),
    .init(chat: 3, day: 2, model: 1, total: 400, input: 390, output: 10),
  ]
  new.called = [.init(chat: 0, day: 1, tool: 0, calls: 4, failed: 1, took: 90, timed: 3), .init(chat: 3, day: 2, tool: 1, calls: 2)]
  new.worked = [.init(chat: 0, day: 1, took: 500)]
  new.hours = [[0, 1, 9, 50], [0, 2, 9, 30], [0, 2, 10, 40], [1, 2, 23, 400]]
  new.accounts = [.init(plan: .codex, lifetime: 9000, peak: 800, streak: 4, days: [.init(day: "2026-11-11", tokens: 11), .init(day: "2026-06-01", tokens: 5)])]
  new.notes = ["One file couldn’t be read."]
  return new
}

@Test func aHistoryComesThroughAsItWas() throws {
  let history = example()
  let data = try JSONEncoder().encode(MacMessage.history(history))
  guard case .history(let back) = try JSONDecoder().decode(MacMessage.self, from: data) else { Issue.record("something else"); return }
  #expect(back == history)
  // The rows go over as plain numbers, and a newer Mac may add some to them.
  let json = try #require(String(data: try JSONEncoder().encode(history.used[1]), encoding: .utf8))
  #expect(json == "[0,1,0,50,40,60,10,5,1]")
  #expect(try JSONDecoder().decode(UsageHistory.Used.self, from: Data("[0,1,0,50,40,60,10,5,1,99]".utf8)) == history.used[1])
  #expect(throws: (any Error).self) { try JSONDecoder().decode(UsageHistory.Used.self, from: Data("[0,1,0]".utf8)) }
}

@Test func aWeekOnlyCountsItsOwnDaysAndPlan() {
  let sums = example().sums(.codex, .week, now: now)
  #expect(sums.tokens.total == 120 && sums.tokens.responses == 3 && sums.calls == 4 && sums.active == 2)
  // Seven days, also the ones with nothing.
  #expect(sums.days.map(\.day) == (6...12).map { String(format: "2026-11-%02d", $0) })
  #expect(sums.days.map(\.tokens.total) == [0, 0, 0, 50, 0, 0, 70])
  #expect(sums.models.map(\.name) == ["gpt-5.5"] && sums.models.first?.chats == 2)
  #expect(sums.projects.map(\.name) == ["", "Clock"])
  #expect(sums.tools.first?.failed == 1 && sums.tools.count == 1)
  #expect(sums.chats.map(\.id).prefix(2) == ["b", "a"] && sums.chats.first { $0.id == "a" }?.took == 500)
  // Opened in these days, though nobody knows what it used.
  #expect(sums.chats.contains { $0.id == "gone" && $0.tokens == 0 })
  #expect(sums.hours[9] == 80 && sums.hours[10] == 40 && sums.hours[23] == 0)
  #expect(sums.account.count == 7 && sums.account.reduce(0) { $0 + $1.tokens.total } == 11)
  // More read again than read at all is a mistake in the file, and nothing goes below zero.
  #expect(example().sums(.codex, .all, now: now).tokens.fresh == 810)
}

@Test func aLongTimeIsShownInMonths() {
  let sums = example().sums(.codex, .all, now: now)
  #expect(sums.days.map(\.day) == ["2026-07", "2026-08", "2026-09", "2026-10", "2026-11"])
  #expect(sums.days.map(\.tokens.total) == [1000, 0, 0, 0, 120])
  #expect(sums.days.last?.tokens.reasoning == 5)
  #expect(example().sums(.claude, .today, now: now).days.map(\.tokens.total) == [400])
  // Nothing at all, and places that aren't there, end nobody's app.
  #expect(UsageHistory().sums(.claude, .all, now: now).days.isEmpty)
  var odd = example()
  odd.used.append(.init(chat: 99, day: 1, model: 0, total: 5))
  odd.used.append(.init(chat: 0, day: -1, model: 0, total: 5))
  odd.called.append(.init(chat: 0, day: 1, tool: 7, calls: 5))
  odd.hours += [[0, 1], [0, 1, 24, 5], [0, 9, 3, 5]]
  #expect(odd.sums(.codex, .all, now: now) == example().sums(.codex, .all, now: now))
}

@Test func daysBelongToTheZoneOfTheMac() {
  // One in the morning in New York is still the same day there, whatever the phone says.
  var history = example()
  let night = Date(timeIntervalSince1970: 1_794_463_200)
  #expect(history.range(.today, night) == "2026-11-12"..."2026-11-12")
  history.zone = "America/Los_Angeles"
  #expect(history.range(.today, night) == "2026-11-11"..."2026-11-11")
}

@Test func aTableIsSafeToOpenInASpreadsheet() {
  let sums = example().sums(.codex, .all, now: now)
  let chats = sums.csv(.chats).components(separatedBy: "\r\n")
  #expect(chats.count == 4)
  // A name is never a formula, and quotes stay in their cell.
  #expect(chats[1].hasPrefix("\"'=Timer\",\"a\",\"gpt-5.5\",\"1050\",\"4\",\"500\",\"true\""))
  #expect(chats[2].hasPrefix("\"Say \"\"hi\"\", twice\","))
  #expect(chats[3] == "\"Gone\",\"gone\",\"\",\"\",\"\",\"\",\"false\"")
  #expect(sums.csv(.tools).hasSuffix("\"exec\",\"Terminal\",\"4\",\"1\",\"1\",\"3\",\"90\""))
  #expect(sums.csv(.models).hasSuffix("\"gpt-5.5\",\"1120\",\"990\",\"180\",\"130\",\"5\""))
  #expect(sums.csv(.projects).components(separatedBy: "\r\n").count == 3)
}

@Test func theRestOfNoctalGoesOverTheLinkToo() throws {
  let id = UUID()
  let asked: [PhoneMessage] = [
    .history, .cost("chat"), .apps, .show(chat: "chat", folder: true), .export(ExportPart(id: id, plan: .claude, isZip: true, start: 0, size: 3, data: Data([1, 2, 3]))),
    .noctal(.logo(25)), .noctal(.logo(nil)),
  ]
  for message in asked { #expect(try JSONDecoder().decode(PhoneMessage.self, from: try JSONEncoder().encode(message)) == message) }
  let answers: [MacMessage] = [
    .cost(ChatCost(id: "chat", estimated: 1.5)), .apps([.init(id: "com.example.app", name: "App")]), .export(ExportState(id: id, got: 3, chats: 2)),
  ]
  for message in answers { #expect(try JSONDecoder().decode(MacMessage.self, from: try JSONEncoder().encode(message)) == message) }
  // A whole part fits into one packet with room to spare.
  let part = ExportPart(id: id, plan: .codex, isZip: true, start: 0, size: ExportPart.length, data: Data(repeating: 255, count: ExportPart.length))
  #expect(try JSONEncoder().encode(PhoneMessage.export(part)).count < Packet.limit / 4)
}

@Test func aMacFromBeforeDoesntTellTheHistory() throws {
  let old = #"{"version":1,"mac":"Mac","hosts":[],"port":47623,"displays":[],"tellsUsage":true}"#
  let welcome = try JSONDecoder().decode(Welcome.self, from: Data(old.utf8))
  #expect(welcome.tellsUsage == true && welcome.tellsHistory == nil)
  #expect(Welcome(mac: "Mac", hosts: [], port: 1, displays: []).tellsHistory == true)
  // And its Noctal knows nothing of the logo.
  #expect(NoctalState().logo == nil)
}
