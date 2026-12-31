import Foundation

/// What uses the Mac: its graphics chip, processor, memory, disk, network and battery, app by app.
public struct MacUsage: Equatable, Sendable {
  public enum Kind: String, CaseIterable, Sendable { case gpu, cpu, memory, disk, network, power }
  /// One thing that is running, under the name a person knows it by.
  public struct Part: Equatable, Sendable {
    public var name: String, value: Double
    public init(_ name: String, _ value: Double) { (self.name, self.value) = (name, value) }
  }
  public init() {}
  /// What each thing uses. GPU and CPU are percent of the whole Mac, memory MB, disk and network MB a second.
  public var parts = [Kind: [Part]]()
  public var totals = [Kind: Double]()
  /// Heat, fans and the like, one fact each.
  public var notes = [String]()
  /// The same from before, with how long ago it goes back.
  public var before = [(span: String, parts: [Kind: [Part]], totals: [Kind: Double])]()
  public static func == (a: Self, b: Self) -> Bool { a.text == b.text }

  // MARK: Asking

  /// Whether the answer is in here. A wrong yes costs two seconds, and a wrong no costs the answer.
  public static func isAsked(_ raw: String) -> Bool {
    let text = " " + Rules.normal(raw.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "'", with: "")) + " "
    func has(_ pattern: String) -> Bool { text.range(of: " (?:" + pattern + ") ", options: .regularExpression) != nil }
    // What is left of a plan is on a website.
    if has("(?:claude|chatgpt|codex|cursor|openai|plan|weekly|phone|iphone|ipad) (?:usage|limits?)|(?:usage|limits?) (?:on|of|for|in) (?:my )?(?:claude|chatgpt|codex|plan|phone|iphone|ipad)") { return false }
    if has("gpu|gpus|cpu|cpus|activity monitor|wattwind|watt wind|resource usage|usages|(?:background|running) process(?:es)?|process(?:es)? (?:is|are) running") { return true }
    let uses = "using|uses|use|used|usage|taking|takes|eating|eats|draining|drains|hogging|hogs|killing|burning"
    let what = "ram|memory|swap|processor|graphics|graphics card|battery|power|energy|network|internet|wifi|wi fi|bandwidth|disk|data"
    if has(uses), has(what), has("whats|what|which|who|how much|how many|anything|something|is|show|list|tell") { return true }
    let mac = "mac|macs|macbook|computer|computers|laptop|machine"
    if has("fan|fans"), has("why|loud|on|running|spinning|fast|noisy") { return true }
    if has(mac), has("slow|slowing|slower|lagging|laggy|lag|hot|warm|heating|overheating|loud|busy|stuttering|freezing") { return true }
    if has(mac + "|background"), has("(?:whats|what|anything|something|everything)(?: is| s| else| thats)* (?:running|doing|happening|going on|using)|what (?:my|the|this) (?:" + mac + ") is doing|what is (?:my|the|this) (?:" + mac + ") doing|whats (?:my|the|this) (?:" + mac + ") doing") { return true }
    return false
  }

  // MARK: Reading what the Mac's own tools print

  public struct Process: Equatable, Sendable {
    public var pid: Int32, cpu: Double, memory: Double, command: String
  }
  /// The last of the lists `top` printed. The first one has no processor numbers yet.
  public static func processes(top printed: String) -> [Process] {
    let lines = printed.split(separator: "\n", omittingEmptySubsequences: false)
    guard let start = lines.lastIndex(where: { $0.hasPrefix("PID ") }) else { return [] }
    return lines[(start + 1)...].compactMap { line in
      let words = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
      guard words.count == 4, let pid = Int32(words[0]), let cpu = Double(words[1]), let memory = megabytes(String(words[2])) else { return nil }
      return Process(pid: pid, cpu: cpu, memory: memory, command: words[3].trimmingCharacters(in: .whitespaces))
    }
  }
  /// How much of the processor is in use, in percent.
  public static func busy(top printed: String) -> Double? {
    guard let line = printed.split(separator: "\n").last(where: { $0.hasPrefix("CPU usage:") }),
      let idle = line.split(separator: ",").last?.split(separator: "%").first.flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) })
    else { return nil }
    return max(0, 100 - idle)
  }
  /// “805M+” and “2272K”, as megabytes.
  static func megabytes(_ word: String) -> Double? {
    let plain = word.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
    guard let unit = plain.last, let n = Double(unit.isLetter ? String(plain.dropLast()) : plain) else { return nil }
    switch unit {
    case "G": return n * 1024
    case "M": return n
    case "K": return n / 1024
    default: return n / 1_048_576
    }
  }
  /// Bytes per process in the last second, from `nettop`.
  public static func traffic(nettop printed: String) -> [(pid: Int32, name: String, bytes: Double)] {
    let lines = printed.split(separator: "\n")
    guard let start = lines.lastIndex(where: { $0.hasPrefix(",") || $0.hasPrefix("time,") }) else { return [] }
    return lines[(start + 1)...].compactMap { line in
      let cells = line.split(separator: ",", omittingEmptySubsequences: false)
      guard cells.count >= 3, let dot = cells[0].lastIndex(of: "."), let pid = Int32(cells[0][cells[0].index(after: dot)...]),
        let down = Double(cells[1]), let up = Double(cells[2]), down + up > 0
      else { return nil }
      return (pid, String(cells[0][..<dot]), down + up)
    }
  }
  /// Wattwind's “python3=9.1;WindowServer=8.1”.
  public static func recorded(_ cell: String) -> [Part] {
    cell.split(separator: ";").compactMap { one in
      guard let cut = one.lastIndex(of: "="), let value = Double(one[one.index(after: cut)...]) else { return nil }
      let name = String(one[..<cut])
      return Part(name == "Claude sessions" ? "Claude Code" : known[name] ?? name, value)
    }
  }
  /// The average over many minutes. Something missing from a minute used next to nothing in it.
  public static func average(_ minutes: [[Part]]) -> [Part] {
    guard !minutes.isEmpty else { return [] }
    return added(minutes.flatMap { $0 }).map { Part($0.name, $0.value / Double(minutes.count)) }
  }
  /// One line for each name, the most first.
  public static func added(_ parts: [Part]) -> [Part] {
    var sums = [String: Double]()
    for part in parts { sums[part.name, default: 0] += part.value }
    return sums.map { Part($0.key, $0.value) }.sorted { ($0.value, $1.name) > ($1.value, $0.name) }
  }

  // MARK: Names

  private static let runners: Set<String> = ["python", "node", "ruby", "perl", "java", "deno", "bun", "sh", "bash", "zsh"]
  private static let known = [
    "WindowServer": "WindowServer (macOS drawing everything on screen)", "kernel_task": "kernel_task (macOS itself, also when it cools the Mac)",
    "mds_stores": "Spotlight indexing", "mds": "Spotlight indexing", "mdworker_shared": "Spotlight indexing", "backupd": "Time Machine",
    "photoanalysisd": "Photos looking through pictures", "mediaanalysisd": "Photos looking through pictures", "cloudd": "iCloud", "bird": "iCloud Drive",
    "fileproviderd": "iCloud Drive and other cloud folders", "coreaudiod": "macOS sound", "bluetoothd": "Bluetooth", "claude": "Claude Code",
  ]
  /// The name a person knows a process by. A helper counts with its app, and a script by what it is, since “python3” says nothing.
  public static func name(path: String, command: String, arguments: [String] = []) -> String {
    let file = path.split(separator: "/").last.map(String.init) ?? command
    let base = file.lowercased().prefix { $0.isLetter }
    if runners.contains(String(base)) {
      guard let script = script(arguments) else { return apps(in: path).last.map { $0 == "Python" ? String(base) : $0 } ?? String(base) }
      let place = script.split(separator: "/").map(String.init)
      if let app = apps(in: script).first { return app + " (" + place.last! + ")" }
      // “server.py” is in a dozen projects, so its folder says which.
      let folder = place.dropLast().last { !["bin", "src", "scripts", "dist", "lib", "build", ".bin"].contains($0) }
      return String(base) + " running " + (place.last ?? script) + (folder.map { " in " + $0 } ?? "")
    }
    if path.contains("/claude/versions/") { return "Claude Code" }
    if let app = apps(in: path).first { return known[app] ?? app }
    return known[file] ?? known[command] ?? (file.isEmpty ? command : file)
  }
  private static func apps(in path: String) -> [String] {
    path.split(separator: "/").filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
  }
  /// Only the file or module. The rest of a command can hold a password.
  private static func script(_ arguments: [String]) -> String? {
    var rest = arguments.dropFirst()[...]
    while let word = rest.first {
      rest = rest.dropFirst()
      if word == "-m" { return rest.first }
      if word == "-c" || word == "-e" { return nil }
      if ["-W", "-X", "-r", "--require", "--import", "-cp", "-classpath"].contains(word) { rest = rest.dropFirst(); continue }
      if !word.hasPrefix("-") { return word.contains("=") || word.contains(" ") && !word.contains("/") ? nil : word }
    }
    return nil
  }

  // MARK: Saying it

  static func amount(_ value: Double, _ kind: Kind) -> String {
    func short(_ n: Double) -> String { n >= 10 ? String(Int(n.rounded())) : String(format: "%.1f", n) }
    switch kind {
    case .gpu, .cpu: return short(value) + "%"
    case .memory: return value >= 1024 ? String(format: "%.1f GB", value / 1024) : "\(Int(value.rounded())) MB"
    case .disk, .network: return value >= 0.1 ? short(value) + " MB/s" : "\(max(1, Int((value * 1024).rounded()))) KB/s"
    case .power: return short(value) + " W"
    }
  }
  private static func least(_ kind: Kind) -> Double {
    switch kind {
    case .gpu, .cpu: 0.1
    case .memory: 50
    case .disk, .network: 0.005
    case .power: 0.05
    }
  }
  private static func lines(_ parts: [Kind: [Part]], _ totals: [Kind: Double], most: Int, says: Bool) -> [String] {
    Kind.allCases.compactMap { kind in
      let title = kind == .gpu || kind == .cpu ? kind.rawValue.uppercased() : kind.rawValue.capitalized
      let total = totals[kind].map { " " + amount($0, kind) + " in all" } ?? ""
      let shown = added(parts[kind] ?? []).filter { $0.value >= least(kind) }.prefix(most)
      guard !shown.isEmpty || !total.isEmpty || says && parts[kind] != nil else { return nil }
      return "- " + title + total + ": " + (shown.isEmpty ? "nothing worth naming" : shown.map { $0.name + " " + amount($0.value, kind) }.joined(separator: ", "))
    }
  }
  /// For the brain to answer from.
  public var text: String {
    var all = ["Now, GPU and CPU in percent of the whole Mac:"] + Self.lines(parts, totals, most: 8, says: true)
    if !notes.isEmpty { all.append("- " + notes.joined(separator: ", ")) }
    for one in before {
      let lines = Self.lines(one.parts, one.totals, most: 5, says: false)
      if !lines.isEmpty { all += ["Average of the " + one.span + ", from Wattwind:"] + lines }
    }
    return all.joined(separator: "\n")
  }
}
