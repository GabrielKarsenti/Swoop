import Foundation
import Policy
import Testing

private let calendar: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "America/New_York")!
  return calendar
}()
private func date(_ day: Int, _ hour: Int = 12, month: Int = 12) -> Date {
  calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
}

@Test func journalAddsUpWhatWasSaid() {
  var journal = Journal()
  let hundred = Array(repeating: "word", count: 100).joined(separator: " ")
  journal.add(.dictation, hundred, app: "Notes", seconds: 40, at: date(23, 9), calendar: calendar)
  journal.add(.dictation, hundred, app: "Mail", seconds: 20, at: date(23, 23), calendar: calendar)
  journal.add(.dictation, "one two - three", app: "Notes", at: date(22), calendar: calendar)
  journal.add(.request, "open the notes", app: "Mail", at: date(21), calendar: calendar)
  #expect(journal.add(.dictation, " … ", app: "Notes", at: date(23), calendar: calendar) == nil)
  let stats = journal.stats(at: date(23, 23), calendar: calendar)
  #expect(stats.total == 203 && stats.week == 203 && stats.dictations == 3 && stats.requests == 1)
  // 200 timed words in a minute. Typing them takes five.
  #expect(stats.pace == 200 && stats.savedMinutes == 4 && stats.streak == 3)
  #expect(stats.points.count == 14 && stats.points.last?.words == 200 && stats.points.dropLast().last?.words == 3)
  #expect(stats.apps.map(\.app) == ["Notes", "Mail"] && stats.apps.map(\.words) == [103, 100])
  // The next morning the streak still stands, a day later it doesn't.
  #expect(journal.stats(at: date(24, 8), calendar: calendar).streak == 3)
  #expect(journal.stats(at: date(25, 8), calendar: calendar).streak == 0)
  #expect(Journal().stats(at: date(23), calendar: calendar).pace == nil)
}

@Test func journalForgetsOnRequest() throws {
  var journal = Journal()
  let one = journal.add(.dictation, "The keys are in the blue box", app: "Notes", at: date(23), calendar: calendar)
  let two = journal.add(.request, "Open the garage plan", app: "Mail", at: date(23), calendar: calendar)
  let first = try #require(one), second = try #require(two)
  journal.add(.dictation, "something private", app: "Notes", at: date(23), keeps: false, calendar: calendar)
  #expect(journal.entries.last?.text == nil && journal.entries.last?.words == 2)
  #expect(journal.found("BLUE keys").map(\.id) == [first] && journal.found("", kind: .request).map(\.id) == [second])
  #expect(journal.found("private").isEmpty && journal.found("notes blue").count == 1)
  journal.hide(second)
  #expect(journal.found("garage").isEmpty)
  journal.delete(first)
  #expect(journal.entries.count == 2 && journal.stats(at: date(23), calendar: calendar).total == 9)
  let copy = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(journal))
  #expect(copy == journal)
  journal.clearEntries()
  #expect(journal.entries.isEmpty && journal.stats(at: date(23), calendar: calendar).total == 9)
  for n in 0..<(Journal.most + 5) { journal.add(.dictation, "word \(n)", app: "Notes", at: date(1), calendar: calendar) }
  #expect(journal.entries.count == Journal.most && journal.entries.first?.text == "word 5")
}
