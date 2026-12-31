import Foundation

/// Control, the only key Swoop needs, and Option next to it.
///
/// - Tap Control twice: Swoop opens, to type to. Twice again: Swoop goes. While it works on something and nobody types
///   to it, two taps bring the box for typing instead, for what they want to add.
/// - Hold Control and Option: Swoop listens at once, wherever the person is, and does what it hears until either
///   key comes up. Then it is there to type to.
/// - Tap both twice: a call begins, and Swoop listens hands-free until it is hung up. Twice again hangs up.
///
/// Control with another key, a click or the scroll wheel is a shortcut like any other. So is Control-Option with
/// another key right away, and then nothing that was heard counts.
/// Fn isn't Swoop's. That is the key for dictating with Speaky.
public struct TalkKeys: Sendable {
  public enum Action: Equatable, Sendable {
    case none
    /// Open Swoop to type, or leave it.
    case type, leave
    /// Listen, and stop listening.
    case talk, rest
    /// It was a shortcut. Forget what was heard, and put Swoop back the way it was.
    case drop
    /// Both were only tapped. Forget what was heard, but a second tap may follow within `both`.
    case slip
    /// Begin a call, or hang up.
    case call
  }
  /// What Swoop is doing when a key arrives.
  public enum Place: Equatable, Sendable { case away, typing, talking, calling }
  private enum State: Equatable {
    case up
    /// Control alone is down since then.
    case down(Double)
    /// Both are down since then, and the mic is on.
    case talking(Double)
    /// Both are down since then, but the mic was on already.
    case both(Double)
    /// Nothing more until the keys come up.
    case spent
  }
  /// A press shorter than this is a tap.
  public static let tap = 0.35
  /// The second tap has to begin this soon after the first one ended.
  public static let pair = 0.4
  /// The same for Control and Option together. Two fingers need a little longer than one.
  public static let both = 0.5
  /// Another key this soon after Control and Option makes it a shortcut.
  public static let shortcut = 0.8
  private var state = State.up
  private var tapped: Double?
  /// When a tap of both ended.
  private var paired: Double?
  public init() {}

  /// The mic is on because the keys are down.
  public var talking: Bool { if case .talking = state { true } else { false } }
  public var isDown: Bool { state != .up }

  /// A modifier went down or up. This is which of them are down now, and `others` means Command, Shift or Fn.
  /// `busy` means that Swoop works on something and nobody is typing to it.
  public mutating func change(
    control: Bool, option: Bool = false, others: Bool = false, place: Place = .away, busy: Bool = false, at time: Double
  ) -> Action {
    switch state {
    case .talking(let since), .both(let since):
      if control, option { return others ? otherKey(at: time) : .none }
      let talked = talking
      state = control || option ? .spent : .up
      guard time - since < Self.tap else {
        paired = nil
        return talked ? .rest : .none
      }
      if paired != nil {
        paired = nil
        return .call
      }
      paired = time
      return talked ? .slip : .none
    default: break
    }
    if let last = paired, time - last > Self.both { paired = nil }
    // One finger may stay down between the two taps.
    if control, option, !others, state != .spent || paired != nil {
      tapped = nil
      let isOn = place == .talking || place == .calling
      state = isOn ? .both(time) : .talking(time)
      return isOn ? .none : .talk
    }
    if control {
      if option || others {
        (tapped, paired) = (nil, nil)
        state = .spent
      } else if state == .up {
        if let last = tapped, time - last > Self.pair { tapped = nil }
        state = .down(time)
      }
      return .none
    }
    let before = state
    // Option may still be down after a shortcut. A new one begins when both are up.
    state = before == .spent && option ? .spent : .up
    guard case .down(let since) = before, time - since < Self.tap, !option else {
      tapped = nil
      return .none
    }
    guard tapped != nil else {
      tapped = time
      return .none
    }
    tapped = nil
    return place == .away || busy ? .type : .leave
  }
  /// Another key, a click or the wheel. With Control that is a shortcut such as Control-C. Once they really talk, it
  /// changes nothing, so the person can use the Mac meanwhile.
  public mutating func otherKey(at time: Double) -> Action {
    (tapped, paired) = (nil, nil)
    switch state {
    case .down, .both: state = .spent
    case .talking(let since) where time - since < Self.shortcut:
      state = .spent
      return .drop
    default: break
    }
    return .none
  }
  /// Escape while Swoop listens goes back to typing. The words that aren't done yet come along.
  /// On a call it belongs to the app in front.
  public mutating func escape(place: Place = .away, at time: Double) -> Action {
    if talking {
      (state, paired) = (.spent, nil)
      return .type
    }
    _ = otherKey(at: time)
    return place == .talking ? .type : .none
  }
}
