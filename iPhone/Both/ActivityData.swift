import ActivityKit
import Foundation

/// A request that goes on while the person does something else.
struct RequestActivity: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var doing = Doing.working
    /// What it is about. Only where the person let the Lock Screen show it, or on the open iPhone.
    var line = ""
    var question: UUID?
    var asks = ""
    /// It can be answered with yes or no.
    var isYesNo = false
    var isOver = false
    var hasFailed = false
    /// The words may be read on the Lock Screen.
    var isOpen = false
  }
  var mac: String
  var started: Date
}

/// Noctal keeps the Mac awake for now.
struct AwakeActivity: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var since: Date
    var until: Date?
    var story: String
  }
  var mac: String
}
