import Carbon.HIToolbox
import CoreGraphics
import IOKit.hidsystem

/// Distinguish the Command keys at the time of the event. A normal Carbon
/// registration for Command-Shift-S would reserve Save As on both sides.
public struct ShortcutFilter {
  public enum Action: Equatable {
    case pass, consume, type, hide
    /// Escape: off the screen, and what runs goes on. Twice: that ends too.
    case leave, stop
  }
  public struct Sides: Equatable {
    public let left, right: Bool
    public init(left: Bool, right: Bool) {
      self.left = left
      self.right = right
    }
  }
  public static let leftCommand = CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))
  public static let rightCommand = CGEventFlags(rawValue: UInt64(NX_DEVICERCMDKEYMASK))
  /// What opens Swoop. The user picks one in the menu.
  public enum Opener: String, CaseIterable, Sendable {
    case rightCommand, controlSpace, optionSpace
    public var title: String {
      switch self {
      case .rightCommand: return "Right ⌘ ⇧ S"
      case .controlSpace: return "⌃ Space"
      case .optionSpace: return "⌥ Space"
      }
    }
    var flags: CGEventFlags { self == .controlSpace ? .maskControl : .maskAlternate }
  }
  public var opener = Opener.rightCommand
  public static func watches(_ code: Int) -> Bool {
    [kVK_ANSI_S, kVK_ANSI_X, kVK_Escape, kVK_Space].contains(code)
  }
  private var captured = Set<Int>()
  /// The second Escape has to come this soon after the first one.
  public static let pair = 0.5
  private var escaped = -10.0
  public init() {}
  public mutating func reset() { captured.removeAll() }
  /// An Escape that did something else for Swoop, such as ending the listening, is also the first of two.
  public mutating func sawEscape(at time: Double) { escaped = time }

  /// The fallback is queried only for a Command-Shift-S event without
  /// device bits. Ambiguous, absent or simultaneous Command keys pass through.
  /// `works` means that something runs, also while the box is gone.
  public mutating func receive(
    code: Int, down: Bool, flags: CGEventFlags, repeated: Bool, visible: Bool,
    relaxed: Bool = false, works: Bool = false, at time: Double = 0,
    fallback: () -> Sides = { Sides(left: false, right: false) }
  ) -> Action {
    guard Self.watches(code) else { return .pass }
    if !down { return captured.remove(code) != nil ? .consume : .pass }
    if repeated { return captured.contains(code) ? .consume : .pass }
    // A lost key-up must never swallow a later, unrelated press.
    captured.remove(code)
    if code == kVK_Space {
      let held = flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn])
      guard opener != .rightCommand, held == opener.flags else { return .pass }
      captured.insert(code)
      return .type
    }
    guard flags.intersection([.maskControl, .maskAlternate, .maskSecondaryFn, .maskHelp]).isEmpty
    else { return .pass }
    // The first one may have put the box away already.
    if code == kVK_Escape, works, time - escaped <= Self.pair {
      escaped = -10
      captured.insert(code)
      return .stop
    }
    // While Swoop listens beside another app, one Escape belongs to that app. Two close Swoop.
    if code == kVK_Escape, visible, relaxed, time - escaped > 1 {
      escaped = time
      return .pass
    }
    if code == kVK_Escape, visible {
      escaped = time
      captured.insert(code)
      return .leave
    }
    guard flags.contains([.maskCommand, .maskShift]) else { return .pass }
    if code == kVK_ANSI_X, visible {
      captured.insert(code)
      return .hide
    }
    guard code == kVK_ANSI_S, opener == .rightCommand, !flags.contains(Self.leftCommand) else { return .pass }
    if !flags.contains(Self.rightCommand) {
      let state = fallback()
      guard state.right, !state.left else { return .pass }
    }
    captured.insert(code)
    return .type
  }
}

/// Legacy voice and dismiss chords are confined to a focused, empty pill
/// or its non-editing states. Ordinary typing never goes through a global Space hook.
public struct PanelChord {
  public enum Key { case space, s, e, other }
  public enum Action: Equatable { case pass, consume, space, spaceThenPass, voice, hide }
  private var held = false
  private var used = false
  private var swallowed: Key?
  public init() {}
  public mutating func reset() { self = Self() }
  public mutating func receive(
    _ key: Key, down: Bool, modified: Bool = false, repeated: Bool = false
  ) -> Action {
    if key == swallowed {
      if !down {
        swallowed = nil
        return .consume
      }
      if repeated { return .consume }
      swallowed = nil
    }
    if key == .space {
      if !down {
        guard held else { return .pass }
        held = false
        return used ? .consume : .space
      }
      if repeated { return held ? .consume : .pass }
      guard !modified else { return .pass }
      held = true
      used = false
      return .consume
    }
    guard down, held, !used else { return .pass }
    used = true
    guard !modified, !repeated, key == .s || key == .e else { return .spaceThenPass }
    swallowed = key
    return key == .s ? .voice : .hide
  }
}
