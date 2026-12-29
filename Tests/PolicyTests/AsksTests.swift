import Foundation
import Testing

@testable import Policy

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func left(_ words: String, slept: Bool = false) -> Unfinished {
  var old = Unfinished(words, began: now, saved: now)
  old.slept = slept
  return old
}

@Test func settledQuestionsGoFromTheScreen() {
  let stopped = "Stopped. Say “go on” for the next: Open Notes"
  #expect(Asks(line: ["Open Notes", "Play music"]).current(stopped) == stopped)
  // Taken out of the line in the window, so the next one is asked for.
  #expect(Asks(line: ["Play music"]).current(stopped) == "Stopped. Say “go on” for the next: Play music")
  #expect(Asks().current(stopped) == "Stopped." && Asks.report(stopped) == "Stopped.")
  #expect(Asks().current("Say “go on” for the next: Open Notes").isEmpty)
  // A reminder above it, and what it was about, stay.
  let both = "Take the pizza out\n\nCouldn’t find “lamp” in Notes. Say “go on” for the next: Open Notes"
  #expect(Asks().current(both) == "Take the pizza out\n\nCouldn’t find “lamp” in Notes.")
  #expect(Asks().current(both + "\n\nWater the plants") == "Take the pizza out\n\nCouldn’t find “lamp” in Notes.\n\nWater the plants")
  // A long one with line breaks is still the same one.
  let long = "Write Sam:\n\nI can’t come to the lab on Thursday, because I have to be somewhere else. " + String(repeating: "Really. ", count: 40)
  let asks = Asks(line: [long])
  #expect(asks.current(asks.adding(.next, to: "Stopped")) == asks.adding(.next, to: "Stopped") && Asks().current(asks.adding(.next, to: "Stopped")) == "Stopped.")
  // Whatever else mentions the words stays as it is.
  for text in ["", "Water the plants", "Going on.", "It stays in line. Say “go on” when you want it, or “forget it”.", "Paused. Say “go on” when I should.", "Paused everything. Say “go on” when I should. You can still dictate.", "I no longer keep “Open Notes” from before. Ask again if you still want it.", "After a stop, say “go on”.\n\n- Or press Go On."] {
    #expect(Asks().current(text) == text, "\(text)")
  }
}
@Test func newsAboutALateOne() {
  let late = Asks.late("open Zoom", for: "5:00 PM")
  #expect(late == "I didn’t do this, because it was for 5:00 PM: “open Zoom”. Say “go on” to do it now.")
  #expect(Asks(line: ["open Zoom"]).current(late) == late && Asks(line: ["Open Notes"]).current(late).isEmpty && Asks().current("It’s finished.\n\n" + late) == "It’s finished.")
  // It asks for the first one in line already.
  #expect(Asks(line: ["open Zoom", "Open Notes"]).adding(.next, to: late) == late)
  #expect(Asks(line: ["open Zoom", "Open Notes"]).current(late + "\n\nStopped. Say “go on” for the next: Open Notes") == late + "\n\nStopped.")
  // Two of them, and only the second is left.
  let other = Asks.late("play the news", for: "5:10 PM")
  #expect(Asks(line: ["play the news"]).current(late + "\n\n" + other) == other)
  let long = "Write Sam:\n\n" + String(repeating: "I can’t come to the lab on Thursday. ", count: 30)
  #expect(!Asks.late(long, for: "noon").contains("\n") && Asks(line: [long]).current(Asks.late(long, for: "noon")) == Asks.late(long, for: "noon") && Asks().current(Asks.late(long, for: "noon")).isEmpty)
}
@Test func whatWasInterrupted() {
  let old = left("Write Sam that I’m late", slept: true), closed = left("Find my flight")
  #expect(Asks(before: old).current(old.story) == old.story && Asks(before: closed).current(old.story).isEmpty && Asks().current(old.story).isEmpty)
  #expect(Asks().current("Everything else goes on. " + closed.story) == "Everything else goes on." && Asks(before: closed).current("Everything else goes on. " + closed.story).hasSuffix(closed.story))
  #expect(Asks().current("Water the plants\n\n" + closed.story) == "Water the plants")
  // One more is open behind it.
  let text = old.story + "\n\n" + Asks.after("Find my flight")
  #expect(Asks(line: ["Find my flight"], before: old).current(text) == text && Asks(line: ["Find my flight"]).current(text).isEmpty && Asks(before: old).current(text) == old.story)
  #expect(Unfinished.story(in: "I no longer keep “Open Notes” from before. Ask again if you still want it.") == nil && Unfinished.story(in: "Stopped. Say “go on” for the next: Open Mail") == nil)
}
@Test func theOpenQuestionStandsNextToTheRest() {
  let asks = Asks(line: ["Open Notes"], before: left("Find my flight"))
  let next = "Say “go on” for the next: Open Notes"
  #expect(asks.adding(.next, to: "") == next && asks.adding(.next, to: "Stopped. Still listening.") == "Stopped. Still listening. " + next)
  #expect(asks.adding(.next, to: "No speech detected") == "No speech detected. " + next && asks.adding(.next, to: "Stopped. " + next) == "Stopped. " + next)
  // An answer stays apart from it, however short it is.
  #expect(asks.adding(.next, to: "It’s 5 PM in London.", isReading: true) == "It’s 5 PM in London.\n\n" + next && asks.adding(.next, to: "One\nTwo") == "One\nTwo\n\n" + next)
  #expect(asks.adding(.before, to: "Going on.") == "Going on. " + asks.before!.story && asks.adding(.before, to: asks.before!.story) == asks.before!.story)
  // Nothing to ask, or nothing with a question of its own.
  #expect(Asks().adding(.next, to: "Stopped.") == "Stopped." && Asks().adding(.before, to: "") == "" && asks.adding(.rest, to: "Paused.") == "Paused." && asks.adding(.hold, to: "") == "")
  // The last question in a text is the newest.
  #expect(asks.questions(in: next + "\n\n" + asks.before!.story) == [.next, .before] && asks.questions(in: asks.before!.story + "\n\n" + Asks.late("Open Notes", for: "noon")) == [.before, .next])
  #expect(asks.questions(in: "Water the plants").isEmpty && Asks().questions(in: next).isEmpty)
}
@Test func namesInReports() {
  #expect(Asks.name("Open  Notes\nand Mail") == "“Open Notes and Mail”")
  let long = "write an email to Professor Hansen that I can’t come to the lab on Thursday because of a doctor’s appointment"
  #expect(Asks.name(long) == "“write an email to Professor Hansen that I can’t come to the lab on…”")
  // Short enough for a report that goes away by itself.
  #expect(("Dropped " + Asks.name(long) + ".").count <= 90 && ("Going on with " + Asks.name(long) + ".").count <= 90)
  #expect(Asks.name(String(repeating: "x", count: 200)).count == 73)
}
@Test func theQuestionStaysInViewNextToNews() {
  var asked = Questions()
  #expect(!asked.isShown)
  asked.ask(.next)
  #expect(asked.isShown && asked.isFresh)
  // A reminder comes up. “No” may be about that one, and “go on” still counts.
  asked.getCompany()
  #expect(asked.isShown && !asked.isFresh && asked.about(.no, open: [.next]) == nil && asked.about(.goOn, open: [.next]) == .next)
  // They went on to something else.
  asked.moveOn()
  #expect(!asked.isShown)
  // Settled in the window, and an older one is still open.
  asked.ask(.before)
  asked.ask(.next)
  asked.close(.next)
  #expect(asked.isShown && !asked.isFresh)
  asked.close(.before)
  #expect(!asked.isShown)
  // Something they said themselves is nothing to show.
  asked.ask(.next)
  asked.ask(.rest, isQuestion: false)
  #expect(!asked.isShown)
}
@Test func onlyOneQuestionAtATime() {
  let old = left("Find my flight", slept: true)
  let asks = Asks(line: ["open Zoom", "Open Notes"], before: old), late = Asks.late("open Zoom", for: "5:00 PM")
  let both = late + "\n\n" + old.story
  // Without saying which, everything that is still open stays in it.
  #expect(asks.current(both) == both)
  // “Go on” would be for the late one, so the other is only told.
  #expect(asks.current(both, about: .next) == late + "\n\nYour Mac went to sleep in the middle of “Find my flight”.")
  #expect(asks.current(both, about: .before) == "I didn’t do this, because it was for 5:00 PM: “open Zoom”.\n\n" + old.story)
  // Once that one is settled, the other asks again.
  #expect(Asks(line: ["open Zoom"]).current(both, about: .next) == late && Asks(before: old).current(both, about: .before) == old.story)
  let failed = "Couldn’t find “lamp” in Notes. Say “go on” for the next: open Zoom"
  #expect(asks.current(failed, about: .before) == "Couldn’t find “lamp” in Notes." && asks.current(failed, about: .next) == failed && asks.current(failed, about: .hold) == "Couldn’t find “lamp” in Notes.")
  #expect(asks.current("Water the plants", about: .before) == "Water the plants")
}
@Test func aPromiseThatNoLongerHolds() {
  let first = Asks.comes("Open Notes", behind: 0), third = Asks.comes("Play\nmusic", behind: 2)
  #expect(first == "I’ll do that next: Open Notes" && third == "It’s in line behind 2 more: Play music")
  // It comes by itself, as long as the line moves.
  #expect(Asks().current(first) == first && Asks().current(third) == third)
  // What came before it failed, and now it waits for a word.
  #expect(Asks(line: ["Open Notes"]).current(first).isEmpty && Asks(line: ["Open Notes"]).current("Couldn’t find “lamp” in Notes.\n\n" + first) == "Couldn’t find “lamp” in Notes.")
  #expect(Asks.comes(String(repeating: "word ", count: 100), behind: 0).count < 225)
}
