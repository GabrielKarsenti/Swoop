import Foundation
import Policy

/// The model on this Mac. It costs nothing, works without the internet, and nothing leaves the Mac.
final class LocalEngine: Thinker, @unchecked Sendable {
  /// One process for everything that thinks here, since a second one would fill the memory.
  static let worker: Worker = {
    let worker = Worker(.model, folder: LocalModel.pick)
    // When the Mac runs out of memory, other apps come first.
    pressure.setEventHandler { [weak worker] in worker?.makeRoom() }
    pressure.resume()
    return worker
  }()
  private static let pressure = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .global())
  private let lock = NSLock()
  private let role: Brain.Role
  init(_ role: Brain.Role) { self.role = role }
  private var turns = [Request.Turn]()
  private var system: String?
  private var epoch = 0
  /// The answer that is being waited for.
  private var asking: Int?
  private var resting = 0.0

  var available: Bool { LocalModel.isThere && lock.withLock { resting < ProcessInfo.processInfo.systemUptime } }
  func rest(_ seconds: Double) { lock.withLock { resting = ProcessInfo.processInfo.systemUptime + seconds } }
  func warm() {
    guard available else { return }
    guard !Self.worker.loaded else {
      // macOS may have packed it away since the last request. Fetching it takes a moment too.
      Task { _ = try? await Self.worker.call(Request(op: "wake")) }
      return
    }
    let rules = role.rules()
    let steps = role.op == "think"
    Task { _ = try? await Self.worker.call(Request(op: "warm", system: rules, deep: steps ? true : nil)) }
  }
  func fresh() { cancel() }
  func outdate() {}
  func cancel() {
    let open = lock.withLock { () -> Int? in
      epoch += 1
      (turns, system) = ([], nil)
      defer { asking = nil }
      return asking
    }
    if let open { Self.worker.halt(open) }
  }
  deinit { cancel() }

  func ask(_ text: String, image: Data?, others: [(name: String, jpeg: Data)], arriving: @escaping @Sendable (String) -> Void) async throws -> String {
    let picture = image ?? others.first?.jpeg
    let number = Self.worker.number()
    let (version, rules, said) = lock.withLock { () -> (Int, String, [Request.Turn]) in
      let rules = system ?? role.rules()
      system = rules
      asking = number
      // Only the newest screen counts, and each one it doesn't have to read again saves a second.
      turns = turns.map { $0.role == "user" ? .init(role: "user", text: Self.past($0.text)) : $0 }
      return (epoch, rules, turns + [.init(role: "user", text: text)])
    }
    defer { lock.withLock { if asking == number { asking = nil } } }
    // What they mean is worked out at the start, and again when something didn't work or they said
    // something new. The steps in between follow from it.
    let deep = role.op == "think" && (said.count == 1 || ["FAILED: ", "THE USER JUST SAID: "].contains(where: text.contains))
    do {
      let reply = try await Self.worker.call(Request(op: role.op, image: picture, system: rules, turns: said, deep: deep), number)
      try Task.checkCancellation()
      let answer = reply.text ?? ""
      #if LAB
        Lab.note("\(role.op) deep \(deep) · \(reply.detail ?? "")")
      #endif
      guard lock.withLock({
        guard epoch == version else { return false }
        turns = said + [.init(role: "assistant", text: answer)]
        return true
      }) else { throw CancellationError() }
      arriving(answer)
      return answer
    } catch {
      // What was said so far belongs to a request that ends here or goes on with another model.
      lock.withLock { if epoch == version { (turns, system) = ([], nil) } }
      if error is Problem { rest(20) }
      throw error
    }
  }
  /// An earlier message without the screen that came with it.
  static func past(_ text: String) -> String {
    guard let start = text.range(of: "FRONT: ", options: text.hasPrefix("FRONT: ") ? .anchored : [])?.lowerBound, let end = text[start...].firstIndex(of: "\n") else { return text }
    return text[...end] + "(The screen as it was then.)\n"
  }
}

/// The two models that run on this Mac.
enum LocalModel {
  /// Qwen3.5 9B, about 8 GB. For small jobs, and when the memory is taken.
  static let small = "qwen"
  /// Gemma 4 26B, about 16 GB. It gets far more requests right and is faster too, since only a part of it works on each word.
  static let large = "gemma"
  /// The same one, with the parts that aren't needed all the time read from the disk as they come up. About
  /// 11 GB and four times slower, and it still gets more right than the small one.
  static let parts = "gemma-parts"
  private static func has(_ name: String) -> Bool {
    FileManager.default.fileExists(atPath: Worker.root.appendingPathComponent("models/" + name + "/config.json").path)
  }
  static var isThere: Bool { [small, parts, large].contains(where: has) }
  /// Which one a request gets. Two at once would fill the memory, so one that runs and does the job well stays.
  @Sendable static func pick(_ op: String, running: String?) -> String {
    let isBig = [large, parts].contains(running)
    if let running, isBig { return running }
    // Small jobs next to a plan don't need the large one.
    let thinks = ["think", "sort"].contains(op) || Engine.order(Engine.plans, for: .everyday).first == .local
    guard thinks || !has(small) else { return small }
    let room = free + (running == small ? 7 : 0)
    #if LAB
      Lab.note("\(op): \(room) GB free, \(running ?? "none") running")
    #endif
    // It needs about 17. The rest comes from other apps' memory that macOS can pack together, which was no trouble in tests.
    if has(large), room >= 13.5 || !has(small) && !has(parts) { return large }
    if has(parts), room >= 9.5 || !has(small) { return parts }
    return small
  }
  /// Which one writes a note. The large one understands reels and TikToks far better, and nobody waits for it.
  @Sendable static func note(_ op: String, running: String?) -> String {
    guard has(small) else { return large }
    // What the running one takes is free again once the other takes its place.
    return running == large || op == "note" && has(large) && free + (running == small ? 7 : 0) >= 13.5 ? large : small
  }
  /// How much memory could be used without pushing other apps out, in GB.
  static var free: Double {
    var info = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let port = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, port) }
    let status = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(port, HOST_VM_INFO64, $0, &count) }
    }
    guard status == KERN_SUCCESS else { return 0 }
    // Free pages, and those that only hold a copy of a file or something not used for a while.
    let pages = Double(info.free_count) + Double(info.inactive_count) + Double(info.purgeable_count)
    return pages * Double(sysconf(_SC_PAGESIZE)) / 1_073_741_824
  }
}
