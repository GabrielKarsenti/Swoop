import Foundation
import Testing

@testable import Policy

private func asked(_ all: Questions.About..., then: Bool = false) -> Questions {
  var questions = Questions()
  all.forEach { questions.ask($0) }
  if then { questions.moveOn() }
  return questions
}

@Test func shortAnswers() {
  for (text, answer) in [
    ("Go on", .goOn), ("go on.", .goOn), ("Okay, go on", .goOn), ("Yes, go ahead", .goOn), ("please continue", .goOn), ("Resume", .goOn), ("keep going please", .goOn),
    ("Yes", .yes), ("yes please", .yes), ("Yeah.", .yes), ("do it", .yes), ("okay do it now", .yes), ("No", .no), ("no thanks", .no), ("Never mind", .no), ("don’t", .no), ("forget that", .no),
    ("Forget it", .forget), ("no, forget it", .forget), ("drop it", .forget), ("Forget about it", .forget), ("not now", .later), ("later", .later),
    ("Stop", .stop), ("cancel", .stop), ("stop that", .stop),
  ] as [(String, ShortAnswer)] { #expect(ShortAnswer(text) == answer, "\(text): \(String(describing: ShortAnswer(text)))") }
  // These are about something, or about everything.
  for text in ["go on Instagram", "continue the story", "yes but shorter", "no, the other one", "stop everything", "forget it was me", "drop it in the folder", "forget them", "stop the music", "", "okay", "later today"] {
    #expect(ShortAnswer(text) == nil, "\(text): \(String(describing: ShortAnswer(text)))")
  }
}
@Test func theNewestQuestionGetsTheAnswer() {
  // Something is left from before, and a newer request failed with one behind it.
  var both = asked(.before, .next)
  for answer in [ShortAnswer.goOn, .forget, .yes, .no] { #expect(both.about(answer, open: [.before, .next]) == .next, "\(answer)") }
  // Once that is settled, the older question counts, and only for the words that it asked for.
  both.close(.next)
  #expect(both.about(.goOn, open: [.before]) == .before && both.about(.forget, open: [.before]) == .before && both.about(.no, open: [.before]) == nil)
  // The Mac fell asleep, and what is in line only waits because of that. Nobody asked about it, also not when an older
  // question about the line was settled long ago.
  #expect(asked(.before).about(.goOn, open: [.before, .next]) == .before && asked(.before).about(.forget, open: [.before, .next]) == .before)
  #expect(both.about(.goOn, open: [.before, .next]) == .before && !both.asked(.next) && both.asked(.before))
  #expect(Questions().about(.goOn, open: [.next, .before]) == .before && Questions().about(.goOn, open: [.rest, .next]) == .next && Questions().about(.goOn, open: []) == nil)
}
@Test func aPauseIsNothingToForget() {
  var paused = asked(.before)
  paused.ask(.rest, isQuestion: false)
  #expect(paused.about(.goOn, open: [.before, .rest]) == .rest && paused.about(.forget, open: [.before, .rest]) == .before && paused.about(.forget, open: [.rest]) == nil)
  for answer in [ShortAnswer.yes, .no, .later, .stop] { #expect(paused.about(answer, open: [.before, .rest]) == nil, "\(answer)") }
  // Something they asked for while everything rests holds still on its own.
  paused.ask(.hold, isQuestion: false)
  #expect(paused.about(.goOn, open: [.before, .rest, .hold]) == .hold && paused.about(.goOn, open: [.before, .rest]) == .rest)
}
@Test func plainWordsOnlyCountRightAfterTheQuestion() {
  for answer in [ShortAnswer.yes, .no, .later, .stop] {
    #expect(asked(.before).about(answer, open: [.before]) == .before, "\(answer)")
    // A reminder came up, or they asked for something else. “Yes” to a newer question must not start an older request.
    #expect(asked(.before, then: true).about(answer, open: [.before]) == nil, "\(answer)")
    // It was settled in the window.
    #expect(asked(.before).about(answer, open: [.next]) == nil, "\(answer)")
  }
  #expect(asked(.before, then: true).about(.goOn, open: [.before]) == .before && asked(.before, then: true).about(.forget, open: [.before]) == .before)
  #expect(asked(.next).about(.stop, open: [.next]) == nil && asked(.next).about(.no, open: [.next]) == .next)
}
@Test func whatIsAboutToBegin() {
  // An older question is open, and the next in line starts in a few seconds. “Stop” is for that one.
  let old = asked(.before)
  for answer in [ShortAnswer.stop, .no, .yes, .later] { #expect(old.about(answer, open: [.before], soon: .next) == nil, "\(answer)") }
  #expect(old.about(.forget, open: [.before], soon: .next) == .before && Questions().about(.forget, open: [], soon: .next) == .next && Questions().about(.goOn, open: [], soon: .next) == .next)
  // After a restart it goes on by itself in two seconds, so every word is about that.
  for answer in [ShortAnswer.stop, .no, .yes, .later, .goOn, .forget] { #expect(Questions().about(answer, open: [.before], soon: .before) == .before, "\(answer)") }
  // Unless something else was asked in that moment.
  let late = asked(.next)
  for answer in [ShortAnswer.no, .yes, .later, .goOn] { #expect(late.about(answer, open: [.before, .next], soon: .before) == .next, "\(answer)") }
  #expect(late.about(.stop, open: [.before, .next], soon: .before) == nil)
  for answer in [ShortAnswer.stop, .no, .yes, .later, .goOn, .forget] { #expect(asked(.before).about(answer, open: [.before], soon: .before) == .before, "\(answer)") }
}
@Test func wordsThatPause() {
  for text in ["hold on", "Hold on.", "hold on a second", "Pause for a moment", "wait a minute", "give me a sec", "just a moment", "one second", "no, hold on"] { #expect(ShortAnswer.holds.contains(Rules.normal(text)), "\(text)") }
  for text in ["wait", "Wait.", "no, wait"] { #expect(ShortAnswer.waits.contains(Rules.normal(text)) && !ShortAnswer.holds.contains(Rules.normal(text)), "\(text)") }
  for text in ["hold on to that file", "wait for Sam", "pause the music", "one second later", "stop", "no", "later"] { #expect(!ShortAnswer.holds.contains(Rules.normal(text)) && !ShortAnswer.waits.contains(Rules.normal(text)), "\(text)") }
}
