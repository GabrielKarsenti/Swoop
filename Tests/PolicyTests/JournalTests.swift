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
  #expect(stats.total == 203 && stats.week == 203 && stats.dictations == 3 && stats.requests == 1 && stats.weekRequests == 1)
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

@Test func journalKeepsWhatSwoopAnswered() throws {
  var journal = Journal()
  func ask(_ text: String, keeps: Bool = true) throws -> UUID {
    let id = journal.add(.request, text, app: "Notes", at: date(23), keeps: keeps, calendar: calendar)
    return try #require(id)
  }
  let list = try ask("what should I bring")
  journal.reply(list, " A blanket\nThe blue cooler ")
  #expect(journal.entries[0].reply == Journal.Reply(text: "A blanket\nThe blue cooler", steps: [], failed: false))
  #expect(journal.found("cooler").map(\.id) == [list] && journal.found("cooler", kind: .dictation).isEmpty)
  // A yes that was waited for is replaced by what came of it. One step says what the text says.
  journal.reply(list, "Opened Notes", steps: ["Open Notes"])
  #expect(journal.entries[0].reply == Journal.Reply(text: "Opened Notes", steps: [], failed: false))
  let steps = try ask("make a note")
  journal.reply(steps, "Done", steps: ["Open Notes", "Write in the chat", "Write in the chat", "Type in password box", "Press New"], failed: true)
  #expect(journal.entries[1].reply == Journal.Reply(text: "Done", steps: ["Open Notes", "Write in the chat", "Press New"], failed: true))
  #expect(journal.found("press new").map(\.id) == [steps])
  // Private answers, answers to private requests, and nothing at all.
  let secret = try ask("what does the note say")
  journal.reply(secret, "The password is tulip-42")
  #expect(journal.entries[2].reply == Journal.Reply(text: nil, steps: [], failed: false) && journal.found("tulip").isEmpty)
  let hidden = try ask("something private", keeps: false)
  journal.reply(hidden, "It is on the desk")
  let empty = try ask("hmm okay")
  journal.reply(empty, " ")
  #expect(journal.entries[3].reply == nil && journal.entries[4].reply == nil)
  let talk = journal.add(.dictation, "hello there", app: "Notes", at: date(23), calendar: calendar)
  journal.reply(try #require(talk), "no")
  #expect(journal.entries[5].reply == nil)
  journal.reply(empty, String(repeating: "word ", count: 3000))
  #expect(journal.entries[4].reply?.text?.count == Journal.longest + 1)
  let copy = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(journal))
  #expect(copy == journal)
  journal.hide(list)
  #expect(journal.entries[0].reply == nil && journal.found("blanket").isEmpty)
}

@Test func journalReadsAnOlderFile() throws {
  let old = #"{"entries":[{"id":"6F1C9A52-6D7E-4B0B-9A57-0B0D0C1E2F3A","at":0,"kind":"request","text":"open the notes","app":"Mail","words":3,"seconds":0}],"days":{}}"#
  let journal = try JSONDecoder().decode(Journal.self, from: Data(old.utf8))
  #expect(journal.entries.first?.text == "open the notes" && journal.entries.first?.reply == nil)
}

@Test(arguments: [
  (true, "Opened Terminal"), (true, "open the command line"), (true, "Your day on 2026-12-24 10 starts late"), (true, "One\nTwo\tThree"),
  (false, "my password is hunter2"), (false, "Terminal password: x"), (false, "123 456 789 012"), (false, "One\nThe PIN is 4411"),
])
func journalTellsWhatIsPrivate(_ keeps: Bool, _ text: String) { #expect(Journal.keeps(text) == keeps) }
