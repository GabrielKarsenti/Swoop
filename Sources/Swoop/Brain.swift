import Foundation
import Policy

/// Something that can answer: a plan the person already pays for, or the model on this Mac.
/// It only ever sends words back, and Swoop decides what to do with them.
protocol Thinker: AnyObject, Sendable {
  /// It is installed, and isn't resting after a problem.
  var available: Bool { get }
  func rest(_ seconds: Double)
  /// Get ready ahead of time, so the first answer comes sooner.
  func warm()
  /// Forget this conversation and get ready for the next one.
  func fresh()
  /// What it was told isn't true any more, so the next conversation gets a new one.
  func outdate()
  func cancel()
  /// `arriving` gets the reply so far each time more of it comes in.
  func ask(_ text: String, image: Data?, others: [(name: String, jpeg: Data)], arriving: @escaping @Sendable (String) -> Void) async throws -> String
}

/// Picks who answers, by what kind of thinking a request takes. A conversation stays with one of them.
final class Brain: @unchecked Sendable {
  private let lock = NSLock()
  private var made = [Engine: Thinker]()
  private var current: Engine?
  /// What it does when nothing else is said, and what it is doing now.
  private let usual: Job
  private var job: Job
  private let role: Role
  /// What it is there for: what it is told, and the form of its answers.
  struct Role: Sendable {
    /// What the local helper calls it, which also sets the form of an answer there.
    let op: String
    let rules: @Sendable () -> String
    /// The fields of an answer, for the tools that can hold a model to them.
    let shape: @Sendable () -> [String: Any]
    static func form(_ fields: [String: Any]) -> [String: Any] {
      ["type": "object", "additionalProperties": false, "required": fields.keys.sorted(), "properties": fields]
    }
    /// Works on a request, step by step.
    static let steps = Role(
      op: "think", rules: { Thinking.rules(Access.now) },
      shape: { form(["do": ["type": "array", "items": ["type": "string"]], "say": ["type": "string"], "more": ["type": "boolean"]]) })
    /// Tells what a message in the middle of a request is.
    static let sorting = Role(
      op: "sort", rules: { Interjection.rules },
      shape: { form(["kind": ["type": "string", "enum": ["question", "cancel", "queue", "change", "add"]], "request": ["type": "string"], "answer": ["type": "string"]]) })
  }
  /// Only this one, whatever is turned on. For checks.
  private let only: Engine?
  init(_ role: Role = .steps, for job: Job = .everyday, only: Engine? = nil) { (self.role, self.usual, self.job, self.only) = (role, job, job, only) }

  private func thinker(_ engine: Engine) -> Thinker {
    lock.withLock {
      if let one = made[engine] { return one }
      let one: Thinker =
        switch engine {
        case .haiku: ClaudeEngine("claude-haiku-5-5", effort: role.op == "sort" ? "low" : "high", role)
        case .sonnet: ClaudeEngine("claude-sonnet-5-6", effort: "low", role)
        // It thinks no longer than the others here, and was both the fastest and the most often right.
        case .opus: ClaudeEngine("claude-opus-5-6", effort: "low", role)
        case .luna: ChatGPTEngine("gpt-6-luna", effort: "low", role)
        case .sol: ChatGPTEngine("gpt-6.2-sol", effort: "low", role)
        case .local: LocalEngine(role)
        }
      made[engine] = one
      return one
    }
  }
  /// Who would answer now.
  var choice: Engine? {
    if let only { return thinker(only).available ? only : nil }
    let (now, job) = lock.withLock { (current, self.job) }
    // A plan that was turned off meanwhile hears nothing more.
    if let now, Engine.plans.allows(now) { return now }
    return first(for: job)
  }
  private func first(for job: Job) -> Engine? { Engine.order(Engine.plans, for: job).first { thinker($0).available } }
  var available: Bool {
    if only == nil, let now = lock.withLock({ current }), !thinker(now).available { return first(for: .everyday) != nil }
    return choice != nil
  }
  var isLocal: Bool { choice == .local }
  /// The stronger model is there and isn't the one that is working.
  var canTryHarder: Bool {
    guard let now = choice, !now.isStrong else { return false }
    return Engine.order(Engine.plans, for: .deep).contains { $0.isStrong && thinker($0).available }
  }
  /// A new request, and what kind of thinking it takes.
  func begin(_ job: Job) {
    guard lock.withLock({ () -> Bool in defer { self.job = job }; return self.job != job }) else { return }
    if let next = choice { thinker(next).warm() }
  }
  /// The model is stuck. The stronger one takes over until this request ends.
  func tryHarder() {
    lock.withLock { job = .deep }
    fresh()
  }

  /// The request is over. The next one starts with the usual model again.
  func end() {
    lock.withLock { job = usual }
    fresh()
  }

  func rest(_ seconds: Double) { for engine in Engine.allCases { thinker(engine).rest(seconds) } }
  /// Who would answer the next request. Which kind it is only shows once it is said, so for requests both get ready.
  private var next: Set<Engine> {
    let likely = usual == .everyday && only == nil ? [choice, first(for: .deep)] : [choice]
    // The model on this Mac is large, so it only loads when it is the one.
    return Set(likely.compactMap { $0 }.filter { $0 != .local || $0 == choice })
  }
  func warm() { for engine in next { thinker(engine).warm() } }
  func fresh() {
    let old = lock.withLock { () -> Engine? in defer { current = nil }; return current }
    let next = next
    if let old, !next.contains(old) { thinker(old).cancel() }
    for engine in next { engine == old ? thinker(engine).fresh() : thinker(engine).warm() }
  }
  func outdate() { for one in lock.withLock({ Array(made.values) }) { one.outdate() } }
  func cancel() {
    let all = lock.withLock { () -> [Thinker] in
      current = nil
      return Array(made.values)
    }
    for one in all { one.cancel() }
  }
  deinit { cancel() }

  func ask(_ text: String, image: Data? = nil, others: [(name: String, jpeg: Data)] = [], arriving: @escaping @Sendable (String) -> Void) async throws -> String {
    guard let engine = choice else { throw Problem("Nothing I can think with is available. Turn on a plan, or run Tools/setup for the model on this Mac.") }
    lock.withLock { current = engine }
    do {
      return try await thinker(engine).ask(text, image: image, others: others, arriving: arriving)
    } catch {
      // The next request may go to another one, which hasn't heard any of this.
      lock.withLock { if current == engine { current = nil } }
      if error is CancellationError { throw error }
      // Whatever it still knows of this conversation must not turn up in a later one.
      thinker(engine).cancel()
      if error is Problem { throw error }
      // Its tool crashed or is broken. That is no reason to end a request another one can go on with.
      thinker(engine).rest(60)
      throw Problem(engine.title + " stopped working. I’ll do without it for a minute.")
    }
  }
}
