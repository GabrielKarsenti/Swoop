import Carbon.HIToolbox
import CoreGraphics
import Testing

@testable import Policy

private let chord: CGEventFlags = [.maskCommand, .maskShift]
private let right = chord.union(ShortcutFilter.rightCommand)
private let left = chord.union(ShortcutFilter.leftCommand)

@Test func onlyRightCommandOpensTyping() {
  for visible in [false, true] {
    for shift: UInt64 in [0, 2, 4] {
      var filter = ShortcutFilter()
      let flags = right.union(CGEventFlags(rawValue: shift))
      #expect(
        filter.receive(
          code: kVK_ANSI_S, down: true, flags: flags, repeated: false, visible: visible) == .type)
      #expect(
        filter.receive(code: kVK_ANSI_S, down: true, flags: flags, repeated: true, visible: true)
          == .consume)
      #expect(
        filter.receive(code: kVK_ANSI_S, down: false, flags: [], repeated: false, visible: true)
          == .consume)
      #expect(
        filter.receive(code: kVK_ANSI_S, down: false, flags: flags, repeated: false, visible: true)
          == .pass)
    }
  }
}

@Test func leftCommandAndAmbiguousModifiersAlwaysPass() {
  for visible in [false, true] {
    for flags in [
      chord, left, left.union(right), right.union(.maskControl), right.union(.maskAlternate),
      right.union(.maskSecondaryFn), right.subtracting(.maskShift), right.subtracting(.maskCommand),
    ] {
      var filter = ShortcutFilter()
      #expect(
        filter.receive(
          code: kVK_ANSI_S, down: true, flags: flags, repeated: false, visible: visible) == .pass)
      #expect(
        filter.receive(code: kVK_ANSI_S, down: true, flags: flags, repeated: true, visible: visible)
          == .pass)
      #expect(
        filter.receive(
          code: kVK_ANSI_S, down: false, flags: flags, repeated: false, visible: visible) == .pass)
    }
  }
}

@Test func deviceIndependentFlagsNeedConfirmedRightKey() {
  for l in [false, true] {
    for r in [false, true] {
      var filter = ShortcutFilter()
      let result = filter.receive(
        code: kVK_ANSI_S, down: true, flags: chord, repeated: false, visible: false,
        fallback: { .init(left: l, right: r) })
      #expect(result == (r && !l ? .type : .pass))
    }
  }
  var filter = ShortcutFilter()
  #expect(
    filter.receive(
      code: kVK_ANSI_S, down: true, flags: left, repeated: false, visible: false,
      fallback: { .init(left: false, right: true) }) == .pass)
}

@Test func closeOnlyWhileOpenWithEitherCommandKey() {
  for (key, flags) in [
    (kVK_Escape, CGEventFlags()), (kVK_Escape, right),
    (kVK_ANSI_X, right), (kVK_ANSI_X, left), (kVK_ANSI_X, chord),
  ] {
    var filter = ShortcutFilter()
    #expect(
      filter.receive(code: key, down: true, flags: flags, repeated: false, visible: false) == .pass)
    #expect(
      filter.receive(code: key, down: true, flags: flags, repeated: false, visible: true) == .hide)
    #expect(
      filter.receive(code: key, down: true, flags: flags, repeated: true, visible: false)
        == .consume)
    #expect(
      filter.receive(code: key, down: false, flags: [], repeated: false, visible: false) == .consume
    )
    #expect(
      filter.receive(code: key, down: true, flags: flags, repeated: false, visible: false) == .pass)
  }
}

@Test func preserveTypingCutForceQuitAndSpotlight() {
  var filter = ShortcutFilter()
  let fixtures: [(Int, CGEventFlags)] = [
    (kVK_ANSI_X, CGEventFlags.maskCommand), (kVK_ANSI_X, right.union(.maskControl)),
    (kVK_Escape, [.maskCommand, .maskAlternate]), (kVK_Space, .maskCommand), (kVK_Space, []),
    (kVK_ANSI_S, []), (kVK_ANSI_E, []), (kVK_ANSI_X, []), (kVK_ANSI_S, .maskCommand),
  ]
  for (key, flags) in fixtures {
    for isDown in [true, false] {
      #expect(
        filter.receive(code: key, down: isDown, flags: flags, repeated: false, visible: true)
          == .pass)
    }
  }
}

@Test func repeatedAndLostKeysCannotActivateOrStealNextPress() {
  var f = ShortcutFilter()
  #expect(
    f.receive(code: kVK_ANSI_S, down: true, flags: right, repeated: true, visible: false) == .pass)
  #expect(
    f.receive(code: kVK_ANSI_S, down: true, flags: right, repeated: false, visible: false) == .type)
  #expect(
    f.receive(code: kVK_ANSI_S, down: true, flags: left, repeated: false, visible: true) == .pass)
  #expect(
    f.receive(code: kVK_ANSI_S, down: false, flags: left, repeated: false, visible: true) == .pass)
  #expect(
    f.receive(code: kVK_ANSI_X, down: true, flags: right, repeated: false, visible: true) == .hide)
  f.reset()
  #expect(
    f.receive(code: kVK_ANSI_X, down: false, flags: [], repeated: false, visible: false) == .pass)
}

@Test func pillStaysUnderTheIconOnEachDisplay() {
  for minX: CGFloat in [-1728, 0, 1728] {
    let bounds = CGRect(x: minX, y: 37, width: 1728, height: 1000)
    let icon = CGRect(x: minX + 1248, y: 1037, width: 24, height: 24)
    let pill = CGRect(origin: PillLayout.origin(below: icon, in: bounds), size: PillLayout.size)
    #expect(pill.midX == icon.midX)
    #expect(pill.maxY == icon.minY - 6)
    #expect(pill.width == 240 && pill.height == 36)
    for edge in [bounds.minX, bounds.maxX - 24] {
      let edgeIcon = CGRect(x: edge, y: 1037, width: 24, height: 24)
      let clamped = CGRect(
        origin: PillLayout.origin(below: edgeIcon, in: bounds), size: PillLayout.size)
      #expect(bounds.contains(clamped))
      #expect(clamped.maxY == pill.maxY)
    }
  }
}

@Test func answerDropsBelowThePillAndStaysOnScreen() {
  for minX: CGFloat in [-1728, 0, 1728] {
    let bounds = CGRect(x: minX, y: 37, width: 1728, height: 1000)
    let pill = CGRect(x: minX + 1100, y: 995, width: 240, height: 36)
    let box = PillLayout.answer(height: 90, by: pill, in: bounds)
    #expect(box.midX == pill.midX && box.maxY == pill.minY - 6)
    #expect(box.width == 340 && box.height == 90)
    #expect(PillLayout.answer(height: 4000, by: pill, in: bounds).height == PillLayout.answerLimit)
    for x in [bounds.minX, bounds.maxX - 240] {
      for y in [bounds.minY, bounds.minY + 100, bounds.minY + 400, bounds.maxY - 36] {
        for height: CGFloat in [10, 90, 4000] {
          let moved = CGRect(x: x, y: y, width: 240, height: 36)
          let fitted = PillLayout.answer(height: height, by: moved, in: bounds)
          #expect(bounds.contains(fitted))
          #expect(!fitted.intersects(moved))
        }
      }
    }
    let low = CGRect(x: minX + 700, y: bounds.minY + 6, width: 240, height: 36)
    #expect(PillLayout.answer(height: 200, by: low, in: bounds).minY == low.maxY + 6)
  }
}

@Test func panelVoiceAndHideRequireHoldingSpace() {
  var chord = PanelChord()
  for key: PanelChord.Key in [.s, .s, .e] {
    #expect(chord.receive(.space, down: true) == .consume)
    #expect(chord.receive(.space, down: true, repeated: true) == .consume)
    #expect(chord.receive(key, down: true) == (key == .s ? .voice : .hide))
    #expect(chord.receive(key, down: true, repeated: true) == .consume)
    #expect(chord.receive(key, down: false) == .consume)
    #expect(chord.receive(.space, down: false) == .consume)
  }
}

@Test func typingSpacesAndLettersDoesNotTriggerCommands() {
  var chord = PanelChord()
  for key: PanelChord.Key in [.s, .e, .other] {
    #expect(chord.receive(.space, down: true) == .consume)
    #expect(chord.receive(.space, down: false) == .space)
    #expect(chord.receive(key, down: true) == .pass)
    #expect(chord.receive(key, down: false) == .pass)
  }
  #expect(chord.receive(.space, down: true) == .consume)
  #expect(chord.receive(.other, down: true) == .spaceThenPass)
  #expect(chord.receive(.s, down: true) == .pass)
  #expect(chord.receive(.space, down: false) == .consume)
}

@Test func leavingPanelOrUsingModifiersCancelsChord() {
  var chord = PanelChord()
  #expect(chord.receive(.space, down: true, modified: true) == .pass)
  #expect(chord.receive(.s, down: true, modified: true) == .pass)
  #expect(chord.receive(.space, down: false) == .pass)
  #expect(chord.receive(.space, down: true) == .consume)
  chord.reset()
  #expect(chord.receive(.e, down: true) == .pass)
  #expect(chord.receive(.space, down: false) == .pass)
  #expect(chord.receive(.space, down: true) == .consume)
  #expect(chord.receive(.s, down: true, modified: true) == .spaceThenPass)
  #expect(chord.receive(.space, down: false) == .consume)
}

@Test func liftingSpaceFirstDoesNotLeakHeldLetter() {
  var chord = PanelChord()
  #expect(chord.receive(.space, down: true) == .consume)
  #expect(chord.receive(.s, down: true) == .voice)
  #expect(chord.receive(.space, down: false) == .consume)
  #expect(chord.receive(.s, down: true, repeated: true) == .consume)
  #expect(chord.receive(.s, down: false) == .consume)
  #expect(chord.receive(.s, down: true) == .pass)
}

@Test func pillGrowsWithItsWords() {
  // 200 points of text on one line, 16 points high.
  func words(_ length: CGFloat) -> (CGFloat) -> CGFloat { { (length / $0).rounded(.up) * 16 } }
  #expect(PillLayout.fit(line: 16, limit: 4, height: words(150)) == PillLayout.size)
  #expect(PillLayout.fit(line: 16, limit: 4, height: words(200)) == CGSize(width: 380, height: 36))
  #expect(PillLayout.fit(line: 16, limit: 4, height: words(600)) == CGSize(width: 380, height: 52))
  #expect(PillLayout.fit(line: 16, limit: 4, height: words(9000)) == CGSize(width: 380, height: 84))
  #expect(PillLayout.fit(line: 16, limit: 4, wide: true, height: words(20)) == CGSize(width: 380, height: 36))

  let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
  let home = CGPoint(x: 600, y: 890)
  let small = PillLayout.frame(PillLayout.size, home: home, in: screen)
  let tall = PillLayout.frame(CGSize(width: 380, height: 84), home: home, in: screen)
  #expect(small == CGRect(x: 600, y: 854, width: 240, height: 36))
  #expect(tall.minX == small.minX && tall.maxY == small.maxY)
  // At the right and bottom edges it moves just enough to stay on screen.
  let corner = PillLayout.frame(CGSize(width: 380, height: 84), home: CGPoint(x: 1190, y: 50), in: screen)
  #expect(corner.maxX == 1434 && corner.minY == 6)
}
