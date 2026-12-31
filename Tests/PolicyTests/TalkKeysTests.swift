import Testing

@testable import Policy

/// Control and Option the way a hand presses them.
private struct Hand {
  var keys = TalkKeys()
  var now = 100.0
  var place = TalkKeys.Place.away
  var busy = false
  var did = [TalkKeys.Action]()
  var isControl = false
  var isOption = false
  mutating func note(_ action: TalkKeys.Action) { if action != .none { did.append(action) } }
  mutating func wait(_ seconds: Double) { now += seconds }
  mutating func press(control: Bool? = nil, option: Bool? = nil, others: Bool = false) {
    (isControl, isOption) = (control ?? isControl, option ?? isOption)
    note(keys.change(control: isControl, option: isOption, others: others, place: place, busy: busy, at: now))
  }
  mutating func key() { note(keys.otherKey(at: now)) }
  mutating func tap() { press(control: true); wait(0.1); press(control: false); wait(0.12) }
  mutating func both() { press(control: true, option: true); wait(0.1); press(control: false, option: false); wait(0.15) }
  mutating func took() -> [TalkKeys.Action] { defer { did = [] }; return did }
}

@Test func twoTapsOpenSwoopAndTwoMoreCloseIt() {
  var hand = Hand()
  hand.tap(); hand.tap()
  #expect(hand.took() == [.type])
  hand.place = .typing
  hand.tap(); hand.tap()
  #expect(hand.took() == [.leave])
  // Also while the mic is on because of its button.
  hand.place = .talking
  hand.tap(); hand.tap()
  #expect(hand.took() == [.leave])
}

@Test func twoTapsBringTheBoxWhileSwoopWorks() {
  for place in [TalkKeys.Place.typing, .away] {
    var hand = Hand(place: place, busy: true)
    hand.tap(); hand.tap()
    #expect(hand.took() == [.type])
  }
}

@Test func oneTapOrTwoSlowOnesDoNothing() {
  for place in [TalkKeys.Place.away, .typing] {
    var hand = Hand(place: place)
    hand.tap(); hand.wait(1); hand.tap(); hand.wait(1)
    #expect(hand.took() == [])
    // Three quick taps are one pair and a single one.
    hand.tap(); hand.tap(); hand.tap(); hand.wait(1)
    #expect(hand.took().count == 1)
  }
}

@Test func controlAndOptionTalkAtOnceFromAnywhere() {
  for place in [TalkKeys.Place.away, .typing] {
    // In either order, and either one ends it.
    for optionFirst in [true, false] {
      var hand = Hand(place: place)
      if optionFirst { hand.press(option: true) } else { hand.press(control: true) }
      hand.wait(0.04)
      hand.press(control: true, option: true)
      #expect(hand.took() == [.talk] && hand.keys.talking)
      hand.place = .talking
      hand.wait(2)
      // They can use the Mac meanwhile.
      hand.key(); hand.wait(40)
      #expect(hand.took() == [])
      if optionFirst { hand.press(option: false) } else { hand.press(control: false) }
      #expect(hand.took() == [.rest] && !hand.keys.talking)
      hand.place = .typing
      hand.wait(0.05)
      hand.press(control: false, option: false)
      hand.wait(0.2)
      // Letting go isn't a tap, so one tap after it does nothing, and two leave.
      hand.tap(); hand.wait(1)
      #expect(hand.took() == [])
      hand.tap(); hand.tap()
      #expect(hand.took() == [.leave])
    }
  }
}

@Test func theyWorkAgainAndAgain() {
  var hand = Hand()
  for _ in 0..<3 {
    hand.press(control: true, option: true); hand.wait(1)
    hand.place = .talking
    hand.press(control: false, option: false); hand.wait(0.05)
    hand.place = .typing
  }
  #expect(hand.took() == [.talk, .rest, .talk, .rest, .talk, .rest])
}

@Test func controlAloneNeverTalks() {
  for place in [TalkKeys.Place.away, .typing, .talking] {
    var hand = Hand(place: place)
    hand.press(control: true); hand.wait(5); hand.press(control: false)
    hand.press(option: true); hand.wait(5); hand.press(option: false)
    #expect(hand.took() == [])
  }
}

@Test func shortcutsWithBothKeysForgetWhatWasHeard() {
  var hand = Hand()
  // Control-Option-Left moves a window.
  hand.press(control: true, option: true); hand.wait(0.2); hand.key()
  #expect(hand.took() == [.talk, .drop])
  hand.key(); hand.wait(1); hand.press(control: false); hand.press(option: false)
  #expect(hand.took() == [])
  // Command joins them.
  hand.press(control: true, option: true); hand.wait(0.1); hand.press(others: true)
  #expect(hand.took() == [.talk, .drop])
  hand.press(control: false, option: false)
  // Command was first.
  hand.press(control: true, option: true, others: true); hand.press(); hand.press(control: false, option: false)
  #expect(hand.took() == [])
  // A slip. Nothing counts, and a second one may follow.
  hand.press(control: true, option: true); hand.wait(0.1); hand.press(control: false, option: false)
  #expect(hand.took() == [.talk, .slip])
}

@Test func tappingBothTwiceBeginsACallAndEndsIt() {
  for place in [TalkKeys.Place.away, .typing] {
    var hand = Hand(place: place)
    hand.both(); hand.both()
    #expect(hand.took() == [.talk, .slip, .talk, .call])
    // On the call the mic is on already. Holding both does nothing, and twice hangs up.
    hand.place = .calling
    hand.wait(3)
    hand.press(control: true, option: true); hand.wait(2); hand.press(control: false, option: false); hand.wait(1)
    hand.both(); hand.wait(1)
    #expect(hand.took() == [])
    hand.both(); hand.both()
    #expect(hand.took() == [.call])
  }
  // The mic is on because of its button.
  var hand = Hand(place: .talking)
  hand.both(); hand.both()
  #expect(hand.took() == [.call])
}

@Test func tappingBothTwiceForgivesFingers() {
  // One key a little before the other, both down and up.
  for controlFirst in [true, false] {
    var hand = Hand()
    for _ in 0..<2 {
      if controlFirst { hand.press(control: true) } else { hand.press(option: true) }
      hand.wait(0.06); hand.press(control: true, option: true); hand.wait(0.12)
      if controlFirst { hand.press(control: false) } else { hand.press(option: false) }
      hand.wait(0.06); hand.press(control: false, option: false); hand.wait(0.2)
    }
    #expect(hand.took() == [.talk, .slip, .talk, .call])
  }
  // One stays down while the other is tapped.
  var hand = Hand()
  hand.press(option: true)
  for _ in 0..<2 { hand.press(control: true); hand.wait(0.1); hand.press(control: false); hand.wait(0.15) }
  #expect(hand.took() == [.talk, .slip, .talk, .call])
}

@Test func onlyTwoQuickTapsOfBothCall() {
  // Too far apart.
  var hand = Hand()
  hand.both(); hand.wait(1); hand.both(); hand.wait(1)
  #expect(!hand.took().contains(.call))
  // The second one is held, so they talk.
  hand.both(); hand.press(control: true, option: true); hand.wait(2); hand.press(control: false, option: false)
  #expect(hand.took() == [.talk, .slip, .talk, .rest])
  // They talked first.
  hand.wait(0.1); hand.both(); hand.wait(1)
  #expect(hand.took() == [.talk, .slip])
  // A key, a click or Command in between or with them.
  hand.both(); hand.key(); hand.both(); hand.wait(1)
  #expect(!hand.took().contains(.call))
  hand.both(); hand.press(control: true, option: true); hand.wait(0.05); hand.key(); hand.press(control: false, option: false); hand.wait(1)
  #expect(hand.took() == [.talk, .slip, .talk, .drop])
  hand.both(); hand.press(control: true, option: true, others: true); hand.wait(0.1); hand.press(control: false, option: false); hand.wait(1)
  #expect(!hand.took().contains(.call))
  // Control twice still opens Swoop, and one of each is neither.
  hand.tap(); hand.tap()
  #expect(hand.took() == [.type])
  hand.wait(1); hand.both(); hand.tap(); hand.wait(1); hand.tap(); hand.both(); hand.wait(1)
  #expect(hand.took() == [.talk, .slip, .talk, .slip])
}

@Test func onACallEscapeIsTheOtherApps() {
  var hand = Hand(place: .calling)
  #expect(hand.keys.escape(place: .calling, at: hand.now) == .none)
  hand.tap(); hand.tap()
  #expect(hand.took() == [.leave])
}

@Test func shortcutsWithControlStayShortcuts() {
  var hand = Hand()
  // Control-C twice, quickly.
  for _ in 0..<2 { hand.press(control: true); hand.wait(0.05); hand.key(); hand.press(control: false); hand.wait(0.1) }
  #expect(hand.took() == [])
  // A tap, a letter, a tap.
  hand.tap(); hand.key(); hand.tap(); hand.wait(1)
  #expect(hand.took() == [])
  // With Command, or with Fn, which is Speaky's.
  for _ in 0..<2 { hand.press(control: true, others: true); hand.wait(0.1); hand.press(control: false); hand.wait(0.1) }
  #expect(hand.took() == [])
}

@Test func escapeGoesBackToTyping() {
  var hand = Hand(place: .typing)
  hand.press(control: true, option: true); hand.wait(4)
  hand.place = .talking
  hand.note(hand.keys.escape(place: hand.place, at: hand.now))
  #expect(hand.took() == [.talk, .type])
  // The keys are still down, and coming up means nothing now.
  hand.place = .typing
  hand.wait(5); hand.press(option: false); hand.press(option: true); hand.press(control: false, option: false)
  #expect(hand.took() == [])
  // The mic was turned on with its button.
  hand.place = .talking
  hand.note(hand.keys.escape(place: hand.place, at: hand.now))
  #expect(hand.took() == [.type])
  // Otherwise Escape belongs to the app in front.
  hand.place = .away
  hand.note(hand.keys.escape(place: hand.place, at: hand.now))
  #expect(hand.took() == [])
}

@Test func theOtherControlKeyChangesNothing() {
  var hand = Hand(place: .typing)
  hand.press(control: true); hand.wait(1); hand.press(control: true); hand.wait(0.2); hand.press(option: true); hand.press(control: true)
  #expect(hand.took() == [.talk])
}
