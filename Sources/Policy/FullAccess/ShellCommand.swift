import Foundation

/// What a shell command does, as far as its words tell.
public enum ShellCommand {
  private static let looking: Set<String> = [
    "ls", "cat", "head", "tail", "wc", "du", "df", "find", "grep", "rg", "mdfind", "mdls", "stat", "file", "pwd", "date", "cal", "uptime", "ps", "sw_vers",
    "system_profiler", "which", "echo", "sort", "uniq", "cut", "uname", "whoami", "id", "hostname", "basename", "dirname", "tree", "cd", "vm_stat", "true",
  ]
  private static let git: Set<String> = ["status", "log", "diff", "show"]
  /// Whether it plainly only reads. When in doubt it doesn't.
  public static func onlyLooks(_ command: String) -> Bool {
    let plain = command.replacingOccurrences(of: #"[0-9]?>\s*/dev/null|2>&1"#, with: " ", options: .regularExpression)
    guard plain.range(of: #"[>`]|\$\(|<\("#, options: .regularExpression) == nil else { return false }
    let parts = plain.components(separatedBy: CharacterSet(charactersIn: "|;&\n")).map { $0.split(separator: " ").map(String.init) }.filter { !$0.isEmpty }
    return !parts.isEmpty && parts.allSatisfy { words in
      if words[0] == "git" { return words.count > 1 && git.contains(words[1]) }
      if words[0] == "defaults" { return words.count > 1 && words[1] == "read" }
      guard looking.contains(words[0]) else { return false }
      return !words.dropFirst().contains { ["-delete", "-exec", "-execdir", "-ok", "-okdir", "-o", "--output", "--pre"].contains($0) || $0.hasPrefix("-fprint") || $0.hasPrefix("--output=") }
    }
  }
}
