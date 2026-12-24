import Foundation

/// Fn and Control as the only keys Swoop needs.
///
/// - Hold Fn: dictate. Double tap Fn, or press Space while holding it: the same, hands-free.
/// - Fn once more finishes. Within half a second of the double tap, a third tap throws it away.
/// - Hold Fn and Control: ask Swoop for something.
/// - Double tap Fn, then tap Control once: Swoop, to type to. Twice: Swoop, to talk to.
/// - In the typed Swoop, a double tap of Control starts talking. In the spoken one, Escape goes
///   back to typing.
/// - Fn at any time leaves Swoop or finishes the dictation.
///
/// It holds no clock. `deadline` says when `tick` wants to be called.
public struct TalkKeys: Sendable {
  public enum Action: Equatable, Sendable {
    case none
    /// Begin a dictation, make it a request, keep it going without the key.
    case start, command, lock
    /// Use what was said, or throw it away.
    case finish, cancel
    /// Close Swoop. Close it and go on with the dictation that has begun. Open it to type, or to talk.
    case leave, alone, type, talk
  }
  /// What Swoop is doing when a key arrives.
  public enum Place: Equatable, Sendable { case away, typing, talking }
  private enum State: Equatable {
    case idle
    /// `inside`: Swoop was open, so a tap leaves it and holding on dictates.
    case held(Double, asking: Bool, inside: Bool)
    /// One tap is over, and a second one may follow. `heard`: the mic is already on.
    case tapped(Double, heard: Bool)
    /// Hands-free, and since when.
    case locked(Double)
    /// Nothing more until the key comes up.
    case spent
  }
  /// A press shorter than this is a tap.
  public static let tap = 0.35
  /// The second tap of Fn has to begin this soon after the first. A third one this soon after the
  /// second was a slip, or a change of mind.
  public static let pair = 0.5
  /// The same for Control, which waits this long before it opens Swoop to type.
  public static let controlPair = 0.4
  private var state = State.idle
  // Control on its own.
  private var pressed: Double?
  private var tapsEnd: Double?
  private var taps = 0
  public init() {}

  public var listening: Bool {
    switch state {
    case .held, .locked, .tapped(_, heard: true): return true
    default: return false
    }
  }
  /// Fn is down right now.
  public var held: Bool {
    if case .held = state { return true }
    return false
  }
  public var deadline: Double? {
    switch state {
    case .held(let since, asking: false, inside: true): return since + Self.tap
    case .tapped(let at, _): return at + Self.pair
    default: return taps == 1 && pressed == nil ? tapsEnd : nil
    }
  }

  /// `others` means Command, Option or Shift is down too, so this is some shortcut.
  public mutating func press(
    down: Bool, others: Bool = false, control: Bool = false, place: Place = .away, at time: Double
  ) -> Action {
    if down { forgetTaps() }
    switch (state, down) {
    case (.idle, true):
      if others { state = .spent; return .none }
      state = .held(time, asking: control, inside: place != .away && !control)
      return control ? .command : .start
    case (.held(let since, let asking, let inside), false):
      guard time - since < Self.tap else { state = .idle; return .finish }
      // A request can't be said in a moment.
      if asking { state = .idle; return .cancel }
      state = .tapped(time, heard: !inside)
      return inside ? .leave : .none
    case (.tapped(_, let heard), true):
      if others { state = .spent; return heard ? .cancel : .none }
      if control { state = .held(time, asking: true, inside: false); return .command }
      state = .locked(time)
      return .lock
    case (.locked(let since), true):
      state = .spent
      return time - since < Self.pair ? .cancel : .finish
    case (.spent, false):
      state = .idle
      return .none
    default: return .none
    }
  }
  /// Control went down or up. `alone` means no other modifier is down.
  public mutating func control(down: Bool, alone: Bool = false, place: Place = .away, at time: Double) -> Action {
    switch state {
    case .held(let since, asking: false, _) where down:
      state = .held(since, asking: true, inside: false)
      return .command
    case .held, .tapped, .spent:
      forgetTaps()
      return .none
    case .idle, .locked: break
    }
    guard isLocked || place == .typing else {
      forgetTaps()
      return .none
    }
    if down {
      if let end = tapsEnd, time > end { taps = 0 }
      pressed = alone ? time : nil
      if !alone { taps = 0 }
      return .none
    }
    guard let began = pressed, time - began < Self.tap else {
      forgetTaps()
      return .none
    }
    pressed = nil
    taps += 1
    tapsEnd = time + Self.controlPair
    guard taps == 2 else { return .none }
    forgetTaps()
    if isLocked { state = .idle }
    return .talk
  }
  /// Space went down while Fn is held: the dictation goes on without the key. In Swoop itself, or
  /// with Control, it is a key like any other.
  public mutating func space(at time: Double) -> Action {
    switch state {
    case .held(_, asking: false, inside: false):
      forgetTaps()
      state = .locked(time)
      return .lock
    case .held: return otherKey(at: time)
    default: return .none
    }
  }
  private var isLocked: Bool {
    if case .locked = state { return true }
    return false
  }
  /// Time passed. Call it when `deadline` comes.
  public mutating func tick(at time: Double) -> Action {
    guard let deadline, time >= deadline else { return .none }
    switch state {
    case .held(let since, _, _):
      state = .held(since, asking: false, inside: false)
      return .alone
    case .tapped(_, let heard):
      state = .idle
      return heard ? .cancel : .none
    default:
      forgetTaps()
      guard isLocked else { return .none }
      state = .idle
      return .type
    }
  }
  private mutating func forgetTaps() { (pressed, tapsEnd, taps) = (nil, nil, 0) }

  /// Another key went down. Right after Fn that is a shortcut such as Fn-Delete, and with Control
  /// it is one such as Control-C.
  public mutating func otherKey(at time: Double) -> Action {
    forgetTaps()
    switch state {
    case .held(let since, _, _) where time - since < 1:
      state = .spent
      return .cancel
    case .tapped(_, let heard):
      state = .idle
      return heard ? .cancel : .none
    default: return .none
    }
  }
  public mutating func escape(place: Place = .away) -> Action {
    forgetTaps()
    switch state {
    case .held: state = .spent
    case .locked, .tapped(_, heard: true): state = .idle
    default: return place == .talking ? .type : .none
    }
    return .cancel
  }
  /// Listening ended for another reason. After a tap that left Swoop, a second one may still come.
  public mutating func ended() {
    switch state {
    case .held: state = .spent
    case .locked, .tapped(_, heard: true): state = .idle
    default: break
    }
    forgetTaps()
  }
}
