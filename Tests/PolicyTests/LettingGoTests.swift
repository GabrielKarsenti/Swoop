import CoreGraphics
import Testing

@testable import Policy

/// After a three-finger swipe macOS believed Control was down, and each tap was a right click.
@Test func aShortcutLetsGoOfItsKeys() throws {
  let shortcuts: [(CGEventFlags, Int64)] = [
    ([.maskControl, .maskSecondaryFn], 59), (.maskCommand, 55), ([.maskCommand, .maskShift], 55), (.maskAlternate, 58), (.maskShift, 56),
    (.maskSecondaryFn, 63),
  ]
  for (flags, code) in shortcuts {
    let event = try #require(LettingGo.event(after: flags))
    #expect(event.type == .flagsChanged)
    #expect(event.flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift, .maskSecondaryFn]).isEmpty)
    #expect(event.getIntegerValueField(.keyboardEventKeycode) == code)
  }
}
@Test func plainKeysLeaveNothingToLetGoOf() {
  #expect(LettingGo.event(after: []) == nil)
  #expect(LettingGo.event(after: .maskNumericPad) == nil)
}
