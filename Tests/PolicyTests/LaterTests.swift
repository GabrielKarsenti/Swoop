import Carbon.HIToolbox
import Foundation
import Testing

@testable import Policy

@Test func timersAndRemindersAreHeard() {
  for (said, later) in [
    ("Remind me in 20 minutes to check the oven.", Later(.after(1200), "Check the oven", says: true)),
    ("remind me to call the dentist in an hour", Later(.after(3600), "Call the dentist", says: true)),
    ("Remind me to stretch in half an hour", Later(.after(1800), "Stretch", says: true)),
    ("In an hour and a half, remind me that the parcel comes", Later(.after(5400), "The parcel comes", says: true)),
    ("set a timer for ten minutes", Later(.after(600), "Time’s up.", says: true)),
    ("In 5 minutes open Notes", Later(.after(300), "Open Notes", says: false)),
    ("Open Notes in 5 minutes", Later(.after(300), "Open Notes", says: false)),
    ("remind me at 5:30 pm to leave", Later(.at(17, 30, sure: true, tomorrow: false), "Leave", says: true)),
    ("remind me to water the plants tomorrow at 9", Later(.at(9, 0, sure: false, tomorrow: true), "Water the plants", says: true)),
    ("At noon, play my music", Later(.at(12, 0, sure: true, tomorrow: false), "Play my music", says: false)),
  ] { #expect(Later.parse(said) == later, "\(said) → \(String(describing: Later.parse(said)))") }
  for said in [
    "Explain heat pumps in five minutes", "Remind me what we said", "In 1990 open source was new", "Open Notes", "What is due at 5?",
    "Text Maya that I’ll be there in 5 minutes", "Type see you in an hour", "Send Maya a note that I leave in 10 minutes", "Meet me at 5", "Tell me about timers", "In 5 minutes or less, explain this", "remind me at 25:00 to go",
  ] { #expect(Later.parse(said) == nil, "\(said)") }
}

@Test func laterComesAtTheRightMoment() {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  let now = calendar.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 14, minute: 10))!
  func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 5, day: day, hour: hour, minute: minute))!
  }
  #expect(Later.When.after(60).date(from: now) == now.addingTimeInterval(60))
  #expect(Later.When.at(5, 0, sure: false, tomorrow: false).date(from: now, in: calendar) == at(4, 17))
  #expect(Later.When.at(2, 0, sure: false, tomorrow: false).date(from: now, in: calendar) == at(5, 2))
  #expect(Later.When.at(9, 0, sure: true, tomorrow: false).date(from: now, in: calendar) == at(5, 9))
  #expect(Later.When.at(9, 0, sure: false, tomorrow: true).date(from: now, in: calendar) == at(5, 9))
  #expect(Later.When.at(3, 0, sure: false, tomorrow: true).date(from: now, in: calendar) == at(5, 15))
  #expect(Later.moment("20m") == .after(1200) && Later.moment("17:30") == .at(17, 30, sure: true, tomorrow: false))
  #expect(Later.moment("tomorrow 9:00") == .at(9, 0, sure: true, tomorrow: true))
  #expect(Later.moment("soon") == nil && Later.moment("24:10") == nil && Later.moment("900h") == nil)
}

@Test func laterNeedsToSayWhat() {
  for text in ["Send it", "send it now", "Delete it", "Do it", "open that", "Click it"] { #expect(Later.vague(text), "\(text)") }
  for text in ["Send the email to Maya", "Open Notes", "Play my music", "Open the Movies folder"] { #expect(!Later.vague(text), "\(text)") }
}

@Test func waitingCanBeCalledOff() {
  for (said, kind, isAll) in [
    ("Cancel my timer.", .timers, false), ("stop watching", .watches, true), ("Cancel all my reminders", .reminders, true), ("Stop watching that", .watches, false), ("cancel the alarm", .timers, false),
    ("clear my timers", .timers, true), ("please cancel my reminder", .reminders, false), ("delete all of my alarms", .timers, true), ("stop the watch", .watches, false), ("end my watches", .watches, true),
  ] as [(String, Later.Cancel.Kind, Bool)] { #expect(Later.cancels(said) == .init(kind, isAll: isAll), "\(said)") }
  for said in ["Stop", "Cancel the order", "Stop the timer app from opening", "watch this", "cancel my timer app subscription", "set a timer"] { #expect(Later.cancels(said) == nil, "\(said)") }
}

@Test func drawingAndTeachingStepsAreRead() {
  #expect(Move.parse("circle 4: Press this to save") == .draw(.ring(.item(4), "Press this to save")))
  #expect(Move.parse("circle 120 300 80 40: Layer masks") == .draw(.ring(.spot(120, 300, 80, 40), "Layer masks")))
  #expect(Move.parse("arrow 100 200 500 480: Drag it here") == .draw(.arrow(from: [100, 200], to: [500, 480], "Drag it here")))
  #expect(Move.parse("note 500 90: This is the toolbar") == .draw(.note(500, 90, "This is the toolbar")))
  #expect(Move.parse("teach 7: Click Export") == .teach(.item(7), "Click Export"))
  for line in ["circle: x", "circle 1 2: x", "circle 10 10 0 5: x", "circle 10 10 2000 5: x", "note 5: x", "note 5 5:", "teach 7:", "arrow 1 2 3: x"] {
    #expect(Move.parse(line) == nil, "\(line)")
  }
  #expect(Move.parse("look all") == .survey && Move.parse("look") == .look)
  #expect(Move.parse("watch the export has finished") == .watch("the export has finished", then: nil, always: false))
  #expect(Move.parse("watch always: a new order comes in THEN: open it") == .watch("a new order comes in", then: "open it", always: true))
  #expect(Move.parse("watch the build is done THEN: open the site") == .watch("the build is done", then: "open the site", always: false))
  #expect(Move.parse("later 20m: say Check the oven") == .later(Later(.after(1200), "Check the oven", says: true)))
  #expect(Move.parse("later 17:30: open Notes") == .later(Later(.at(17, 30, sure: true, tomorrow: false), "open Notes", says: false)))
  #expect(Move.parse("later soon: open Notes") == nil)
  // After a lesson Swoop looks again by itself.
  #expect(Plan(#"{"do":["teach 7: Click Export"],"say":""}"#)?.more == true)
  #expect(Plan(#"{"do":["circle 7: Here"],"say":""}"#)?.more == false)
}

@Test func theOpeningShortcutCanChange() {
  func press(_ opener: ShortcutFilter.Opener, _ code: Int, _ flags: CGEventFlags) -> ShortcutFilter.Action {
    var filter = ShortcutFilter()
    filter.opener = opener
    return filter.receive(code: code, down: true, flags: flags, repeated: false, visible: false)
  }
  let old: CGEventFlags = [.maskCommand, .maskShift, ShortcutFilter.rightCommand]
  #expect(press(.rightCommand, kVK_ANSI_S, old) == .type && press(.controlSpace, kVK_ANSI_S, old) == .pass)
  #expect(press(.controlSpace, kVK_Space, .maskControl) == .type && press(.optionSpace, kVK_Space, .maskAlternate) == .type)
  #expect(press(.controlSpace, kVK_Space, [.maskControl, .maskShift]) == .pass && press(.controlSpace, kVK_Space, []) == .pass)
  #expect(press(.rightCommand, kVK_Space, .maskControl) == .pass)
  var filter = ShortcutFilter()
  filter.opener = .controlSpace
  _ = filter.receive(code: kVK_Space, down: true, flags: .maskControl, repeated: false, visible: false)
  #expect(filter.receive(code: kVK_Space, down: true, flags: .maskControl, repeated: true, visible: false) == .consume)
  #expect(filter.receive(code: kVK_Space, down: false, flags: [], repeated: false, visible: true) == .consume)
}

@Test func aDelayIsNeverCutOff() {
  // Talking takes a while, and “Open Notes” alone would already be a request.
  for said in ["Open Notes in five minutes", "Close Safari in an hour", "In five minutes open Notes and then open Calendar"] {
    var ahead = Ahead()
    let words = said.split(separator: " ").map(String.init)
    for count in 1...words.count {
      let steps = ahead.observe(words.prefix(count).joined(separator: " "), at: Double(count) * 0.4)
      #expect(steps.isEmpty, "\(words.prefix(count).joined(separator: " ")) → \(steps)")
    }
  }
}
