import Foundation
import Policy
import os

/// Reads each sentence a second time with the more accurate model before it is handed over. It begins in the
/// pause after the last word, so the words are usually there by the time the sentence counts as over.
@MainActor final class Careful {
  private let rereader: Rereader
  /// One reading at a time. While one takes too long, the next sentence doesn't wait behind it.
  private let free = OSAllocatedUnfairLock(initialState: false)
  private var tape = Tape()
  private var voiced = Voiced()
  /// The sentences before this one: where each began, and its words.
  private var earlier = [(from: Double, text: String)]()
  private var begin = 0.0
  private var look: (at: Double, words: Task<String?, Never>)?
  /// The loudest tenth of a second in this sentence, the last loud one, and the last one that could be heard at all.
  private var peak: Float = -45
  private var loud: Double?
  private var faint = 0.0
  /// More sound from before doesn't help, and takes longer.
  private static let context = 25.0
  private static let patience = 1.5

  init(_ models: URL, isNeeded: Bool) {
    rereader = Rereader(models)
    guard isNeeded, Rereader.ready(models) else { return }
    Task.detached(priority: .userInitiated) { [rereader, free] in
      // Another program can keep the Neural Engine busy.
      for wait in [2, 10, 30, 0] {
        do {
          try await rereader.warm()
          free.withLock { $0 = true }
          return
        } catch { try? await Task.sleep(for: .seconds(wait)) }
      }
    }
  }
  func clear() {
    tape.clear()
    voiced.clear()
    earlier = []
    look = nil
    fresh(0)
  }
  private func fresh(_ at: Double) {
    begin = at
    peak = -45
    loud = nil
    faint = at
  }
  func hear(_ sound: [Float]) {
    guard !sound.isEmpty else { return }
    tape.add(sound)
    voiced.hear(sound)
    let level = 10 * log10(sound.reduce(0) { $0 + $1 * $1 } / Float(sound.count) + 1e-10)
    peak = max(peak, level)
    if level > peak - 28 { faint = tape.end }
    if level > peak - 20 { loud = tape.end }
    guard let loud, tape.end - loud > 0.22, (look?.at ?? -1) < loud else { return }
    look = read(until: tape.end)
  }
  /// Somebody talked since the last sentence was handed over. Next to that sentence it is clear what is only the
  /// room. Even “yes” takes longer than this.
  var hasVoice: Bool { talked >= 0.1 }
  private var talked: Double { voiced.seconds(from: from, after: begin, until: tape.end) }
  private var from: Double { earlier.first { begin - $0.from < Self.context }?.from ?? begin }
  private func read(until end: Double) -> (at: Double, words: Task<String?, Never>)? {
    guard free.withLock({ ready in defer { ready = false }; return ready }) else { return nil }
    let sound = tape.sound(from: from, until: end)
    return (end, Task.detached(priority: .userInitiated) { [rereader, free] in
      defer { free.withLock { $0 = true } }
      return try? await rereader.read(sound)
    })
  }
  /// The careful words for the sentence that just ended. The quick ones stay when those aren't there soon,
  /// since somebody waits for an answer. `more` means listening goes on.
  func words(_ quick: String, names: [String], more: Bool) async -> String {
    let end = more ? tape.gap(before: tape.end) : tape.end
    var text = quick
    if !quick.isEmpty {
      // Whatever could be heard since the last look has to be read too.
      if look == nil || look!.at < min(faint, end) {
        if let look { _ = await Self.soon(look.words) }
        look = read(until: end)
      }
      if let look, let careful = await Self.soon(look.words) {
        let old = earlier.filter { $0.from >= from }.map(\.text).filter { !$0.isEmpty }.joined(separator: " ")
        text = Hearing.choose(quick: quick, careful: Hearing.tail(of: careful, after: old, like: quick), names: names, voice: old.isEmpty ? nil : talked)
      }
    }
    look = nil
    guard more else {
      clear()
      return text
    }
    earlier.append((begin, text))
    earlier.removeAll { end - $0.from > Self.context }
    tape.cut(at: earlier.first?.from ?? end)
    fresh(end)
    return text
  }
  private static func soon(_ task: Task<String?, Never>) async -> String? {
    let (stream, feed) = AsyncStream<String?>.makeStream()
    Task.detached(priority: .userInitiated) {
      feed.yield(await task.value)
      feed.finish()
    }
    Task.detached {
      try? await Task.sleep(for: .seconds(patience))
      feed.finish()
    }
    for await text in stream { return text }
    return nil
  }
}
