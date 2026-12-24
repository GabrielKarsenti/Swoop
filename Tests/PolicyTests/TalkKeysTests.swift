import Policy
import Testing

/// Fn and Control the way a hand presses them, with the clock the app keeps for them.
private struct Hand {
  var keys = TalkKeys()
  var place = TalkKeys.Place.away
  var now = 0.0
  var did = [TalkKeys.Action]()
  mutating func note(_ action: TalkKeys.Action) {
    guard action != .none else { return }
    did.append(action)
    // What the app does with it decides what the next key means.
    switch action {
    case .leave, .alone: place = .away
    case .type: place = .typing
    case .talk: place = .talking
    default: break
    }
  }
  mutating func wait(_ seconds: Double) {
    let end = now + seconds
    while let due = keys.deadline, due <= end {
      now = due
      note(keys.tick(at: now))
    }
    now = end
  }
  mutating func fn(_ down: Bool, control: Bool = false) { note(keys.press(down: down, control: control, place: place, at: now)) }
  mutating func control(_ down: Bool, alone: Bool = true) { note(keys.control(down: down, alone: alone, place: place, at: now)) }
  mutating func tapFn() { fn(true); wait(0.1); fn(false); wait(0.12) }
  mutating func tapControl() { control(true); wait(0.1); control(false); wait(0.12) }
  mutating func took() -> [TalkKeys.Action] { defer { did = [] }; return did }
}

@Test func holdingFnDictatesAndDoubleTappingKeepsGoing() {
  var hand = Hand()
  hand.fn(true); hand.wait(3); hand.fn(false)
  #expect(hand.took() == [.start, .finish])
  hand.wait(1)
  hand.tapFn(); hand.tapFn()
  #expect(hand.took() == [.start, .lock])
  hand.wait(30)
  #expect(hand.keys.listening && !hand.keys.held && hand.took().isEmpty)
  hand.tapFn()
  hand.wait(2)
  #expect(hand.took() == [.finish] && !hand.keys.listening)
}

/// The same as Wispr Flow: half a second for the second tap, and half a second to take it back.
@Test func aThirdQuickTapThrowsItAway() {
  var hand = Hand()
  hand.tapFn(); hand.tapFn(); hand.tapFn(); hand.wait(2)
  #expect(hand.took() == [.start, .lock, .cancel] && !hand.keys.listening && hand.keys.deadline == nil)
  // Half a second later the same tap keeps the words.
  hand.tapFn(); hand.tapFn(); hand.wait(0.4); hand.tapFn(); hand.wait(2)
  #expect(hand.took() == [.start, .lock, .finish])
  // An unhurried second tap still counts.
  hand.fn(true); hand.wait(0.1); hand.fn(false); hand.wait(0.45); hand.tapFn(); hand.wait(1)
  #expect(hand.took() == [.start, .lock] && hand.keys.listening)
}

@Test func spaceKeepsAHeldDictationGoing() {
  var hand = Hand()
  hand.fn(true); hand.wait(1.5); hand.note(hand.keys.space(at: hand.now)); hand.wait(0.1)
  // The key repeats, and then both come up.
  #expect(hand.keys.space(at: hand.now) == .none)
  hand.fn(false); hand.wait(8)
  #expect(hand.took() == [.start, .lock] && hand.keys.listening && !hand.keys.held)
  // Fn with Space ends it too, and the Space does nothing more.
  hand.fn(true); hand.wait(0.1)
  #expect(hand.keys.space(at: hand.now) == .none)
  hand.fn(false); hand.wait(1)
  #expect(hand.took() == [.finish] && !hand.keys.listening)
  // With Control, and in Swoop itself, it is a key like any other.
  hand.fn(true, control: true); hand.wait(0.2); hand.note(hand.keys.space(at: hand.now)); hand.fn(false); hand.wait(1)
  #expect(hand.took() == [.command, .cancel])
  #expect(hand.keys.space(at: hand.now) == .none)
}

@Test func oneTapOfFnDoesNothing() {
  var hand = Hand()
  hand.tapFn()
  #expect(hand.keys.listening)
  hand.wait(1)
  #expect(hand.took() == [.start, .cancel] && !hand.keys.listening && hand.keys.deadline == nil)
  // Two slow taps are two single taps.
  hand.tapFn(); hand.wait(0.6); hand.tapFn(); hand.wait(1)
  #expect(hand.took() == [.start, .cancel, .start, .cancel])
}

@Test func fnWithControlAsksSwoop() {
  var hand = Hand()
  hand.fn(true); hand.wait(0.1); hand.control(true, alone: false); hand.wait(2); hand.control(false); hand.fn(false)
  #expect(hand.took() == [.start, .command, .finish])
  // Control first is the same.
  hand.wait(1); hand.control(true); hand.wait(0.05); hand.fn(true, control: true); hand.wait(2); hand.fn(false); hand.control(false)
  #expect(hand.took() == [.command, .finish])
  // Nobody can ask for something in a tenth of a second.
  hand.wait(1); hand.fn(true, control: true); hand.wait(0.1); hand.fn(false); hand.wait(1)
  #expect(hand.took() == [.command, .cancel])
}

@Test func controlAfterADoubleTapOpensSwoop() {
  // Once to type.
  var hand = Hand()
  hand.tapFn(); hand.tapFn(); hand.tapControl()
  #expect(hand.took() == [.start, .lock])
  hand.wait(1)
  #expect(hand.took() == [.type] && hand.place == .typing && !hand.keys.listening)
  // From there twice to talk, and Escape back to typing.
  hand.tapControl(); hand.tapControl()
  #expect(hand.took() == [.talk] && hand.place == .talking)
  hand.wait(20)
  hand.note(hand.keys.escape(place: hand.place))
  #expect(hand.took() == [.type] && hand.place == .typing)
  // Escape in the typed one is left to the box itself.
  #expect(hand.keys.escape(place: .typing) == .none)
  hand.tapFn(); hand.wait(1)
  #expect(hand.took() == [.start, .leave] && hand.place == .away)

  // Twice to talk right away.
  hand.tapFn(); hand.tapFn(); hand.tapControl(); hand.tapControl()
  #expect(hand.took() == [.start, .lock, .talk])
  hand.wait(5)
  // While talking, Control on its own means nothing.
  hand.tapControl(); hand.wait(1); hand.tapControl(); hand.tapControl(); hand.wait(1)
  #expect(hand.took().isEmpty)
  hand.tapFn(); hand.wait(1)
  #expect(hand.took() == [.start, .leave])
}

@Test func fnLeavesSwoopFromAnywhere() {
  for place in [TalkKeys.Place.typing, .talking] {
    var hand = Hand(place: place)
    hand.tapFn(); hand.wait(1)
    #expect(hand.took() == [.start, .leave])
    // Holding on goes straight to a dictation, and the first word isn't lost.
    hand.place = place
    hand.fn(true); hand.wait(2); hand.fn(false)
    #expect(hand.took() == [.start, .alone, .finish])
    // Two taps leave and then listen, though leaving ended the first dictation.
    hand.wait(1); hand.place = place
    hand.tapFn(); hand.keys.ended(); hand.tapFn()
    #expect(hand.took() == [.start, .leave, .lock] && hand.keys.listening)
    hand.wait(1); hand.tapFn(); _ = hand.took()
    // Asking for one more thing doesn't close what is going on.
    hand.wait(1); hand.place = place
    hand.fn(true); hand.wait(0.1); hand.control(true, alone: false); hand.wait(2); hand.fn(false)
    #expect(hand.took() == [.start, .command, .finish] && hand.place == place)
  }
}

@Test func shortcutsStayShortcuts() {
  var hand = Hand()
  // Fn-Delete, and Fn with Command.
  hand.fn(true); hand.wait(0.1); hand.note(hand.keys.otherKey(at: hand.now)); hand.wait(0.1); hand.fn(false); hand.wait(1)
  #expect(hand.took() == [.start, .cancel])
  #expect(hand.keys.press(down: true, others: true, at: hand.now) == .none)
  #expect(hand.keys.press(down: false, at: hand.now + 0.1) == .none)
  // Control-C twice while dictating hands-free, a long press, and Control with Shift.
  hand.wait(1); hand.tapFn(); hand.tapFn(); _ = hand.took()
  for _ in 0..<2 { hand.control(true); hand.note(hand.keys.otherKey(at: hand.now)); hand.wait(0.1); hand.control(false); hand.wait(0.1) }
  hand.control(true); hand.wait(0.8); hand.control(false); hand.wait(1)
  hand.control(true, alone: false); hand.wait(0.1); hand.control(false); hand.wait(1)
  #expect(hand.took().isEmpty && hand.keys.listening)
  // Typing while it listens changes nothing, and Escape throws the dictation away.
  #expect(hand.keys.otherKey(at: hand.now) == .none)
  #expect(hand.keys.escape() == .cancel && hand.keys.escape() == .none)
  // Control taps outside Swoop belong to the other app.
  hand.tapControl(); hand.tapControl(); hand.wait(1)
  #expect(hand.took().isEmpty && hand.keys.deadline == nil)
  // It ended some other way while the key was down.
  hand.fn(true); hand.wait(1); hand.keys.ended(); hand.fn(false); _ = hand.took()
  hand.wait(1); hand.fn(true)
  #expect(hand.took() == [.start])
}
