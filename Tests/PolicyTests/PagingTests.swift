import Foundation
import Testing

@testable import Policy

@Test func aScrollKeepsSomeOfTheScreen() {
  #expect(Paging.points(screens: 1, height: 800) == 640)
  #expect(Paging.points(screens: 3, height: 800) == 1920)
  #expect(Paging.points(screens: 99, height: 800) == 6400 && Paging.points(screens: 0, height: 800) == 640)
  #expect(Paging.parts(of: 250) == [120, 120, 10] && Paging.parts(of: 240) == [120, 120] && Paging.parts(of: 0).isEmpty)
}
@Test func theScrollBarStopsAtItsEnds() {
  #expect(abs(Paging.bar(from: 0.2, direction: -1, points: 400, visible: 500, content: 2500) - 0.4) < 0.0001)
  #expect(abs(Paging.bar(from: 0.5, direction: 1, points: 400, visible: 500, content: nil) - 0.4) < 0.0001)
  #expect(Paging.bar(from: 0.9, direction: -1, points: 4000, visible: 500, content: 2500) == 1)
  #expect(Paging.bar(from: 0.1, direction: 1, points: 4000, visible: 500, content: 2500) == 0)
  #expect(Paging.isAtEnd(1, direction: -1) && !Paging.isAtEnd(1, direction: 1) && Paging.isAtEnd(0, direction: 1) && !Paging.isAtEnd(0.5, direction: -1))
}
@Test func aScrollToFindSomethingIsFollowedByALook() throws {
  let plan = try #require(Plan(#"{"do":["scroll down 2"],"say":"","more":false}"#))
  #expect(plan.readsOn(for: "what does the last review say") && plan.readsOn(for: "when is the lab due"))
  for said in ["scroll down", "Keep scrolling", "go down a little", "take me to the bottom", "page down"] { #expect(!plan.readsOn(for: said), "\(said)") }
  let press = try #require(Plan(#"{"do":["scroll down","press 3 Next"],"say":"","more":false}"#))
  #expect(!press.readsOn(for: "open the next one"))
}
@Test func theEndOfAPageIsNoReasonToPressSomethingElse() {
  let line = Reminder.line(for: "when is the lab due", failed: "FAILED: Scroll down. This is already the bottom, so there is nothing more to scroll to.")
  #expect(line.contains("nothing more that way") && !line.contains("Use point"))
  #expect(Thinking.rules([]).contains("Don't press other items to get to something that scrolling would show"))
}
@Test func aQuestionAboutAPageMeansScrollingToItsEnd() {
  for said in ["What did Oona say about the tent?", "when is the lab due", "find the review from Leo", "Swoop, how many reviews are there"] {
    #expect(Reminder.line(for: said).contains("use scroll down"), "\(said)")
  }
  for said in ["open notes", "text Maya I'm late", "scroll down", "show me how to export this"] { #expect(!Reminder.line(for: said).contains("use scroll down"), "\(said)") }
  // At the end there is nothing left to scroll to.
  #expect(!Reminder.line(for: "when is the lab due", failed: "FAILED: Scroll down. Nothing moved.").contains("use scroll down"))
}
