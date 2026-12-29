import CoreGraphics

/// Letting go of ⌘, ⌃, ⌥, ⇧ and Fn after a shortcut that Swoop sent for the whole Mac.
///
/// macOS keeps believing they are down after such a shortcut, until someone presses a real key. Every
/// click then counts as one with that key held, and a click with Control is a right click.
public enum LettingGo {
  /// The event that ends it. Nil when nothing was held.
  public static func event(after flags: CGEventFlags, from source: CGEventSource? = nil) -> CGEvent? {
    guard let code = code(flags), let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return nil }
    event.type = .flagsChanged
    event.flags = []
    return event
  }
  /// One key stands for all of them, because the event says that none is down anymore.
  static func code(_ flags: CGEventFlags) -> CGKeyCode? {
    let keys: [(CGEventFlags, CGKeyCode)] = [(.maskControl, 59), (.maskCommand, 55), (.maskAlternate, 58), (.maskShift, 56), (.maskSecondaryFn, 63)]
    return keys.first { flags.contains($0.0) }?.1
  }
}
