import Foundation

/// What Noctal could be started with from Terminal, when it was an app of its own. Scripts that use these words go on working:
///   Swoop.app/Contents/MacOS/Swoop --keep-awake-until-agents-finish
public enum StartOptions {
  /// Said to the Swoop that is already open, by one that was only started to pass these on.
  public static let news = "local.swoop.assistant.options"
  private static let known: Set<String> = ["--keep-awake-indefinitely", "--keep-awake-until-agents-finish", "--or-agents-idle", "--chats", "--pair-iphone"]
  private static let left = "--codex-left="

  /// Only the words that mean something here.
  public static func among(_ arguments: [String]) -> [String] { arguments.filter { known.contains($0) || $0.hasPrefix(left) } }

  public static func wishes(_ arguments: [String]) -> [AwakeWish] {
    let has = Set(arguments).contains
    var wishes = [AwakeWish]()
    if has("--chats") { wishes.append(.open(.chats)) }
    if has("--pair-iphone") { wishes.append(.open(.phone)) }
    // The most exact one counts, as it did in Noctal. A number that makes no sense keeps nothing awake.
    if let limit = arguments.first(where: { $0.hasPrefix(left) }) {
      if let percent = Int(limit.dropFirst(left.count)), (0...99).contains(percent) {
        wishes.append(.keep(AwakeRule(whenDone: has("--or-agents-idle"), low: [.init(.codex, isWeek: true, left: percent)])))
      }
    } else if has("--keep-awake-until-agents-finish") {
      wishes.append(.keep(AwakeRule(whenDone: true)))
    } else if has("--keep-awake-indefinitely") {
      wishes.append(.keep(AwakeRule()))
    }
    return wishes
  }
}
