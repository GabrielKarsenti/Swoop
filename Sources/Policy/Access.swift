import Foundation
import os

/// How much Swoop may do. Each switch is the user's own choice, and all of them start off.
public struct Access: OptionSet, Hashable, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }

  /// Type into password boxes.
  public static let passwordBoxes = Access(rawValue: 1)
  /// Work in password managers and Keychain Access.
  public static let passwordApps = Access(rawValue: 2)
  /// Read, copy and reveal passwords that are on screen. Claude gets to see them too.
  public static let secrets = Access(rawValue: 4)
  /// Send, delete, buy and the like at once, without asking or counting down.
  public static let freely = Access(rawValue: 8)
  /// Open files outside the usual folders, programs and scripts included.
  public static let anyFile = Access(rawValue: 16)
  public static let full: Access = [.passwordBoxes, .passwordApps, .secrets, .freely, .anyFile]

  public struct Switch: Sendable {
    public let access: Access
    public let title, risk: String
  }
  public static let switches = [
    Switch(
      access: .passwordBoxes, title: "Type in password boxes",
      risk: "Swoop can fill in password boxes, so a request it mishears could too."),
    Switch(
      access: .passwordApps, title: "Work in password apps",
      risk: "Swoop can open and use password managers and Keychain Access. For harder requests, what they show goes to Claude over the internet."),
    Switch(
      access: .secrets, title: "Read passwords on screen",
      risk: "Swoop can reveal, read and copy passwords and codes. For harder requests, what it reads goes to Claude over the internet."),
    Switch(
      access: .freely, title: "Act without asking or counting down",
      risk: "Swoop sends, deletes, buys and runs commands at once. A misheard request can’t be stopped in time."),
    Switch(
      access: .anyFile, title: "Open any file or program",
      risk: "Swoop can open hidden files, scripts and installers."),
  ]

  /// How a request names a password box. Only a real one will do, never the closest text box.
  public static let box = "password"
  /// “Type tulip in the password box”, and what comes after it.
  static func fill(_ text: String) -> (words: String, rest: String)? {
    let shape = #/(?i)(?:type|enter|put|fill in)\s+(.+?)\s+(?:in|into)\s+(?:the|my|that|this)\s+(?:password|passcode|pin)\s+(?:box|field)(?:,?\s+(?:and then|and|then)\s+(.+?))?[.!]?/#
    guard let found = text.wholeMatch(of: shape) else { return nil }
    let words = String(found.1).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
    return words.isEmpty || words.count > 200 || !ActionPolicy.clean(words) ? nil : (words, String(found.2 ?? ""))
  }

  /// Tests set this for themselves only.
  @TaskLocal static var trial: Access?
  private static let chosen = OSAllocatedUnfairLock(initialState: Access())
  public static var now: Access { trial ?? chosen.withLock { $0 } }
  public static func use(_ access: Access) { chosen.withLock { $0 = access.intersection(.full) } }
  public static func allows(_ access: Access) -> Bool { now.isSuperset(of: access) }
}
