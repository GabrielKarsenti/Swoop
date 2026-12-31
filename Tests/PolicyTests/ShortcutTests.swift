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
      filter.receive(code: key, down: true, flags: flags, repeated: false, visible: true)
        == (key == kVK_Escape ? .leave : .hide))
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

/// Escape once and then again after `gap` seconds. The first one puts the box away.
private func escapes(gap: Double, works: Bool, relaxed: Bool = false) -> [ShortcutFilter.Action] {
  var filter = ShortcutFilter()
  let first = filter.receive(code: kVK_Escape, down: true, flags: [], repeated: false, visible: true, relaxed: relaxed, works: works, at: 50)
  _ = filter.receive(code: kVK_Escape, down: false, flags: [], repeated: false, visible: relaxed, works: works, at: 50)
  return [
    first,
    filter.receive(code: kVK_Escape, down: true, flags: [], repeated: false, visible: relaxed, relaxed: relaxed, works: works, at: 50 + gap),
  ]
}

@Test func oneEscapeLeavesAndTwoStopWhatRuns() {
  #expect(escapes(gap: 0.2, works: true) == [.leave, .stop])
  // A later one belongs to the app in front, and so does any when nothing runs.
  #expect(escapes(gap: 0.8, works: true) == [.leave, .pass])
  #expect(escapes(gap: 0.2, works: false) == [.leave, .pass])
  // While Swoop listens beside another app, the first one is that app's.
  #expect(escapes(gap: 0.2, works: true, relaxed: true) == [.pass, .stop])
  // The first one ended the listening.
  var filter = ShortcutFilter()
  filter.sawEscape(at: 50)
  #expect(filter.receive(code: kVK_Escape, down: true, flags: [], repeated: false, visible: true, works: true, at: 50.3) == .stop)
  // Without a first one that was Swoop's, two in another app stay there.
  filter = ShortcutFilter()
  for time in [50, 50.2] {
    #expect(filter.receive(code: kVK_Escape, down: true, flags: [], repeated: false, visible: false, works: true, at: time) == .pass)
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

@Test func theBoxStaysWhereItWasPutOnEveryScreen() {
  for minX: CGFloat in [-1728, 0, 1728] {
    let bounds = CGRect(x: minX, y: 37, width: 1728, height: 1000)
    func pill(_ spot: PillLayout.Spot) -> CGRect {
      PillLayout.frame(PillLayout.size, home: PillLayout.home(spot, in: bounds), in: bounds)
    }
    let first = pill(.start)
    #expect(first.midX == bounds.midX && first.minY == bounds.minY + 28)
    #expect(first.width == 240 && first.height == 36)
    // Put somewhere, saved and opened again, it is in the same place.
    for x in stride(from: bounds.minX + 6, through: bounds.maxX - 246, by: 98.5) {
      for y in [bounds.minY + 6, bounds.minY + 40, bounds.midY, bounds.maxY - 42] {
        let put = CGRect(x: x, y: y, width: 240, height: 36)
        let spot = PillLayout.spot(home: PillLayout.home(dragged: put, in: bounds), in: bounds, screen: "Desk")
        let back = pill(spot)
        #expect(abs(back.minX - put.minX) <= 0.5 && abs(back.minY - put.minY) <= 0.5)
        // It can be dragged while it is wide, and the small one is where it belongs.
        for size in [CGSize(width: 380, height: 84)] {
          let home = PillLayout.home(spot, in: bounds)
          let big = PillLayout.frame(size, home: home, in: bounds)
          let small = PillLayout.home(dragged: big, in: bounds)
          #expect(PillLayout.frame(size, home: small, in: bounds) == big, "\(size) at \(put)")
        }
      }
    }
    // A spot from a bigger screen or a broken file still lands on this one.
    for spot in [PillLayout.Spot(x: -3, y: 9), .init(x: 1, y: 1), .init(x: 0, y: -1)] { #expect(bounds.contains(pill(spot))) }
  }
}

@Test func answerDropsBelowThePillAndStaysOnScreen() {
  for minX: CGFloat in [-1728, 0, 1728] {
    let bounds = CGRect(x: minX, y: 37, width: 1728, height: 1000)
    let pill = CGRect(x: minX + 1100, y: 995, width: 240, height: 36)
    let box = PillLayout.answer(height: 90, by: pill, in: bounds)
    #expect(box.minX == pill.minX && box.maxY == pill.minY - 6)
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
  let big = CGSize(width: 380, height: 84)
  // Near the top it grows down, near the bottom up. In the middle both sides move.
  let top = CGPoint(x: 600, y: 890)
  let small = PillLayout.frame(PillLayout.size, home: top, in: screen)
  let tall = PillLayout.frame(big, home: top, in: screen)
  #expect(small == CGRect(x: 600, y: 854, width: 240, height: 36))
  #expect(tall.midX == small.midX && tall.maxY == small.maxY)
  let bottom = PillLayout.frame(big, home: CGPoint(x: 600, y: 64), in: screen)
  #expect(bottom.midX == 720 && bottom.minY == 28)
  // Near a side it grows away from that side.
  #expect(PillLayout.frame(big, home: CGPoint(x: 20, y: 600), in: screen).minX == 20)
  #expect(PillLayout.frame(big, home: CGPoint(x: 1190, y: 600), in: screen).maxX == 1430)
  let corner = PillLayout.frame(big, home: CGPoint(x: 1200, y: 40), in: screen)
  #expect(corner.maxX == 1434 && corner.minY == 6)
  // The answer lines up with the edge that stays still.
  for (side, home) in [(PillLayout.Side.left, CGPoint(x: 20, y: 600)), (.center, CGPoint(x: 600, y: 600)), (.right, CGPoint(x: 1190, y: 600))] {
    #expect(PillLayout.side(home: home, in: screen) == side)
    let one = PillLayout.answer(height: 90, by: PillLayout.frame(PillLayout.size, home: home, in: screen), side: side, in: screen)
    let two = PillLayout.answer(height: 90, by: PillLayout.frame(CGSize(width: 380, height: 36), home: home, in: screen), side: side, in: screen)
    #expect(one == two)
  }
}

@Test func answersAreAsWideAsTheirLines() {
  // Boxes of 16-point rows with 30 points beside the text and 28 above and below it.
  func width(_ lines: [CGFloat], room: CGFloat = 1440) -> CGFloat {
    PillLayout.answerWidth(lines: lines, sides: 30, in: room) { width in
      28 + 16 * lines.reduce(0) { $0 + max(1, ($1 / (width - 30)).rounded(.up)) }
    }
  }
  // Short text stays small, and a line that just missed the old box now finishes.
  #expect(width([40]) == PillLayout.size.width)
  #expect(width([120, 377, 210]) == 407)
  #expect(width([529.5]) == 560)
  // One long paragraph doesn't cut the lines that can finish.
  #expect(width([1500, 480]) >= 510)
  // A paragraph leaves no word alone on the last row.
  let paragraph = width([1000])
  let rows = 1000 / (paragraph - 30)
  #expect(paragraph <= PillLayout.answerWide && rows.rounded(.up) - rows < 0.75)
  // More than fits is easier to read wide, and nothing is wider than the screen.
  #expect(width(Array(repeating: 1000, count: 30)) > 500)
  #expect(width([500, 2000], room: 420) <= 408 && width([370, 2000], room: 420) == 400)
  let pill = CGRect(x: 1180, y: 860, width: 240, height: 36)
  let box = PillLayout.answer(height: 90, width: 560, by: pill, in: CGRect(x: 0, y: 0, width: 1440, height: 900))
  #expect(box.maxX == 1434 && box.width == 560)
}

@Test func thumbnailsTakeTheirRoomFromTheWords() {
  // 160 points of words fit the small bar, but not beside a picture.
  let one: (CGFloat) -> CGFloat = { $0 >= 160 ? 16 : 32 }
  #expect(PillLayout.fit(line: 16, limit: 4, height: one) == PillLayout.size)
  #expect(PillLayout.fit(line: 16, limit: 4, extra: 26, height: one).width == PillLayout.wide)
}

@Test func theClipboardKnowsWordsFromPictures() {
  for text in [nil, "", " \n", "https://example.com/cat.png?w=200", "Screenshot 2027-01-15 at 09.41.00.png", "file:///Users/me/cat.jpg"] {
    #expect(Clip.prefersImage(over: text), "\(text ?? "nothing")")
  }
  for text in ["Buy milk", "See https://example.com/cat.png", "Name\tPrice\nMilk\t2", "notes.txt"] {
    #expect(!Clip.prefersImage(over: text), "\(text)")
  }
  #expect(Clip.isPicture(file: "/a/B.HEIC") && !Clip.isPicture(file: "/a/b.pdf"))
}
