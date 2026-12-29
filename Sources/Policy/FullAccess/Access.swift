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
  /// Answer macOS's own pop-ups and fill in the administrator password, when the user's words ask for it.
  public static let prompts = Access(rawValue: 32)
  public static let full: Access = [.passwordBoxes, .passwordApps, .secrets, .freely, .anyFile, .prompts]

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
      risk: "Swoop can open and use password managers and Keychain Access. While a Claude or ChatGPT plan is on, what they show goes there over the internet."),
    Switch(
      access: .secrets, title: "Read passwords on screen",
      risk: "Swoop can reveal, read and copy passwords and codes. While a Claude or ChatGPT plan is on, what it reads goes there over the internet."),
    Switch(
      access: .freely, title: "Act without asking or counting down",
      risk: "Swoop sends, deletes and buys at once. A misheard request can’t be stopped in time. With all of these switches on, it also runs commands by itself, which can change or delete any of your files, and has its own code changed when you ask for that."),
    Switch(
      access: .anyFile, title: "Open any file or program",
      risk: "Swoop can open hidden files, scripts and installers."),
    Switch(
      access: .prompts, title: "Answer macOS’s own pop-ups",
      risk: "When you ask, Swoop can press Allow for an app and fill in your administrator password. A misheard request could give an app your camera, files or screen, or approve a change to the system."),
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
  /// While another app's request runs, nothing the user turned on for themselves counts, unless they trust it.
  public static var now: Access { Visitor.isLimited ? [] : trial ?? chosen.withLock { $0 } }
  public static func use(_ access: Access) { chosen.withLock { $0 = access.intersection(.full) } }
  public static func allows(_ access: Access) -> Bool { now.isSuperset(of: access) }
}
