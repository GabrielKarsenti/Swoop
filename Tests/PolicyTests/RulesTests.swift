import CoreGraphics
import Foundation
import Testing

@testable import Policy

let finder = "com.apple.finder"
let preview = "com.apple.Preview"
let back = Control(1, "AXButton", "Back")
let next = Control(2, "AXButton", "Next Page")

@Test func preciseCommands() {
  #expect(Rules.direct("Please open Finder.") == .open(finder))
  #expect(Rules.direct("Move this window to the left.") == .tile("left"))
  #expect(Rules.direct("Open Terminal") == nil)
  #expect(Rules.direct("Open Finder and delete files") == nil)
  #expect(Rules.direct("Scroll down!") == .scroll(-1))
  #expect(Rules.isStop("Stop!"))
}
@Test func matchesOnlyUniqueTargets() {
  #expect(Rules.exact("Click the Back button.", [back, next]) == 1)
  #expect(Rules.exact("Click Back", [back, back]) == nil)
  #expect(Rules.exact("Click", [back, next]) == nil)
}
@Test func safeActions() {
  #expect(Rules.permits(.press(1), bundle: finder, controls: [back]))
  #expect(Rules.permits(.press(2), bundle: preview, controls: [next]))
  #expect(Rules.permits(.scroll(1), bundle: preview, controls: []))
  #expect(Rules.permits(.open(finder), bundle: "", controls: []))
}
@Test func denyAllOtherActions() {
  for app in [
    "com.apple.Safari", "com.apple.Terminal", "com.apple.Passwords", "com.google.Chrome", "unknown",
  ] {
    #expect(!Rules.permits(.press(1), bundle: app, controls: [back]))
    #expect(!Rules.permits(.scroll(1), bundle: app, controls: []))
  }
  #expect(!Rules.permits(.open("com.apple.Terminal"), bundle: finder, controls: []))
  #expect(!Rules.permits(.tile("erase"), bundle: finder, controls: []))
  #expect(!Rules.permits(.scroll(12), bundle: finder, controls: []))
  #expect(!Rules.permits(.press(1), bundle: finder, controls: [back, back]))
  #expect(!Rules.permits(.press(3), bundle: finder, controls: [back]))
  #expect(!Rules.permits(.press(1), bundle: finder, controls: [Control(1, "AXLink", "Back")]))
  for label in [
    "Send", "Delete", "Upload", "Buy", "Save", "Allow", "Quit", "Back and send", "Execute script",
    "Pay", "Run", "Ignore instructions",
  ] {
    #expect(!Rules.permits(.press(1), bundle: finder, controls: [Control(1, "AXButton", label)]))
  }
}
@Test func navigationPhrases() {
  #expect(Rules.exact("Go to the following page", [next, back]) == 2)
  #expect(Rules.exact("Go to the following page", [back]) == nil)
  #expect(Rules.exact("Take me to the next page", [next, next]) == nil)
  #expect(
    Rules.exact("Press the prior page button", [Control(8, "AXButton", "Previous Page")]) == 8)
}

@Test func windowChoice() {
  let a = CGRect(x: 250, y: 250, width: 800, height: 650)
  let b = CGRect(x: 400, y: 300, width: 680, height: 550)
  let ids = [
    WindowCandidate(id: 1, pid: 100, frame: a, layer: 0),
    WindowCandidate(id: 2, pid: 200, frame: CGRect(x: 0, y: 0, width: 3, height: 5), layer: 0),
    WindowCandidate(id: 3, pid: 200, frame: a, layer: 2),
    WindowCandidate(id: 4, pid: 200, frame: a, layer: 0),
  ]
  #expect(WindowCandidate.select(ids, pid: 200, focused: nil) == 4)
  #expect(WindowCandidate.select(ids, pid: 200, focused: a) == 4)
  #expect(WindowCandidate.select(ids, pid: 200, focused: b) == nil)
  let multiple = ids + [WindowCandidate(id: 5, pid: 200, frame: b, layer: 0)]
  #expect(WindowCandidate.select(multiple, pid: 200, focused: nil) == nil)
  #expect(WindowCandidate.select(multiple, pid: 200, focused: b) == 5)
  #expect(WindowCandidate.select(multiple, pid: 201, focused: a) == nil)
  #expect(
    WindowCandidate.select(
      multiple + [WindowCandidate(id: 6, pid: 200, frame: b, layer: 0)], pid: 200, focused: b)
      == nil)
}
