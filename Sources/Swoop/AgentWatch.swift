import Foundation
import Policy

/// What Claude Code and Codex work on right now.
enum AgentWatch {
  /// The chats that are being worked on.
  static func busy() async -> Set<String> {
    Set(claude.filter { $0.isBusy == true }.map(\.id)).union(await codex.filter { $0.value == true }.keys)
  }
  private static var claude: [(pid: Int32, id: String, isBusy: Bool?)] {
    let folder = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/sessions")
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return files.filter { $0.pathExtension == "json" }.compactMap { (try? Data(contentsOf: $0)).flatMap(Agents.claude) }.filter { kill($0.pid, 0) == 0 }
  }
  /// Codex keeps the files of its open chats open.
  private static var codex: [String: Bool?] {
    get async {
      let list = await Command.run("/usr/sbin/lsof", ["-nP", "-a", "-u", String(getuid()), "-c", "codex", "-Fn"]).text
      var found = [String: Bool?]()
      for line in Set(list.split(separator: "\n")) where line.hasPrefix("n/") && line.hasSuffix(".jsonl") && line.contains("/rollout-") {
        let file = URL(fileURLWithPath: String(line.dropFirst()))
        found[ChatBook.id(of: file)] = .some(end(of: file, 262_144) ?? end(of: file, 8_388_608))
      }
      return found
    }
  }
  private static func end(of file: URL, _ count: UInt64) -> Bool? {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    try? handle.seek(toOffset: size > count ? size - count : 0)
    return (try? handle.readToEnd()).flatMap(Agents.codex)
  }
}
