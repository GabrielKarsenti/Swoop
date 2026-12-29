import Foundation

/// What Swoop is doing, in one word. The menu bar, the Dock, the window and the phone all show this one.
public enum Doing: String, Codable, CaseIterable, Sendable {
  /// Working on a request. Waiting for the person's yes. Keeping an eye on something. Told to hold still.
  /// Open with nothing to do. Not running.
  case working, asking, watching, paused, idle, closed

  public init(works: Bool, asks: Bool, watches: Bool, isPaused: Bool) {
    self = asks ? .asking : isPaused ? .paused : works ? .working : watches ? .watching : .idle
  }
  public var title: String {
    switch self {
    case .working: return "Working"
    case .asking: return "Needs you"
    case .watching: return "Watching over"
    case .paused: return "Paused"
    case .idle: return "Nothing running"
    case .closed: return "Closed"
    }
  }
  /// What the icon means, for the window.
  public var meaning: String {
    switch self {
    case .working: return "Swoop is doing something you asked for."
    case .asking: return "Something waits for your yes."
    case .watching: return "Swoop keeps an eye on something and acts only when it has to."
    case .paused: return "Your request, or everything, holds still until you say go on."
    case .idle: return "Swoop is open and does nothing."
    case .closed: return "Swoop isn’t running, so it has no icon in the menu bar."
    }
  }
  /// The small sign on the paper plane. Open with nothing to do has none.
  public var sign: String? {
    switch self {
    case .working: return "ellipsis"
    case .asking: return "exclamationmark"
    case .watching: return "eye.fill"
    case .paused: return "pause.fill"
    case .idle, .closed: return nil
    }
  }
}
