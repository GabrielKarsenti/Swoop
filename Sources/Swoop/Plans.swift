import Foundation
import Policy

/// How much of the person's Claude and ChatGPT plans is left. Their own signed-in tools say it, so Swoop
/// never sees a sign-in, and asking uses nothing up.
@MainActor
final class Plans: ObservableObject {
  @Published private(set) var limits = [PlanLimit]()
  @Published private(set) var isAsking = false
  private var asked = Date.distantPast
  private var answered = [AwakeRule.Plan: Date]()

  /// What each plan said last, and when.
  var told: [(limit: PlanLimit, at: Date)] { limits.compactMap { limit in answered[limit.plan].map { (limit, $0) } } }

  private var asking: Task<Void, Never>?
  /// Whoever wants to know while somebody else asks gets the same answer.
  func refresh(after seconds: Double = 60) async {
    if let asking { return await asking.value }
    guard Date().timeIntervalSince(asked) > seconds else { return }
    let mine = Task { await ask() }
    asking = mine
    await mine.value
    asking = nil
  }
  private func ask() async {
    (isAsking, asked) = (true, Date())
    async let claude = Self.claude()
    async let codex = Self.codex()
    let new = await [(AwakeRule.Plan.claude, claude), (.codex, codex)]
    for (plan, found) in new where !found.isEmpty {
      limits = (limits.filter { $0.plan != plan } + found).sorted { ($0.plan == .claude ? 0 : 1, $0.isWeek ? 1 : 0) < ($1.plan == .claude ? 0 : 1, $1.isWeek ? 1 : 0) }
      answered[plan] = Date()
    }
    isAsking = false
  }
  /// For pictures of the window.
  func use(_ sample: [PlanLimit]) { (limits, asked) = (sample, .distantFuture) }

  private static func claude() async -> [PlanLimit] {
    guard let tool = ClaudeEngine.tool else { return [] }
    let out = await Command.run(
      tool.path, ["-p", "/usage", "--output-format", "json", "--no-session-persistence", "--strict-mcp-config", "--setting-sources", ""], limit: 40)
    let answer = (try? JSONSerialization.jsonObject(with: out.data)) as? [String: Any]
    return PlanLimit.claude(answer?["result"] as? String ?? "")
  }
  private static func codex() async -> [PlanLimit] {
    let tools = ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex", "/Applications/Codex.app/Contents/Resources/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
    guard let tool = tools.first(where: FileManager.default.isExecutableFile) else { return [] }
    let asks = """
      {"id":0,"method":"initialize","params":{"clientInfo":{"name":"swoop","title":"Swoop","version":"1"}}}
      {"method":"initialized","params":{}}
      {"id":1,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":true}}

      """
    let out = await Command.run(tool, ["app-server", "--listen", "stdio://"], input: asks, limit: 25) { answer($0) != nil }
    return answer(out.data).map(PlanLimit.codex) ?? []
  }
  private nonisolated static func answer(_ data: Data) -> Data? {
    // The last line may still be coming.
    guard let end = data.lastIndex(of: 10) else { return nil }
    return data[..<end].split(separator: 10).first { ((try? JSONSerialization.jsonObject(with: $0)) as? [String: Any])?["id"] as? Int == 1 }
  }
}
