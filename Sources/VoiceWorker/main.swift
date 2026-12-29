import AVFoundation
import CoreML
import FluidAudio
import Foundation
import Policy
import os

struct Request: Decodable {
  let op: String
  let text: String?
  /// Names to listen for, such as apps and projects.
  let names: [String]?
  let samples: Data?
  let rate: Double?
  /// The words so far are a whole command, so a short pause ends it.
  let quick: Bool?
  /// Get ready to tell voices apart.
  let who: Bool?
}
struct Reply: Encodable {
  var text: String?
  var audio: Data?
  var ended: Bool?
  var error: String?
  /// Whether the large speech model is the one listening.
  var large: Bool?
  /// Whose voice the sentence so far is, as numbers to compare, and for how many seconds
  /// somebody talked.
  var voice: [Float]?
  var seconds: Double?
}
enum Failure: Error { case invalidAudio, badRequest, missingResources }
func emit(_ result: Reply) throws {
  var data = try JSONEncoder().encode(result)
  data.append(10)
  try FileHandle.standardOutput.write(contentsOf: data)
}
func pcm(_ samples: Data?, rate: Double?) throws -> AVAudioPCMBuffer {
  guard let data = samples, let sampleRate = rate, (8000...192000).contains(sampleRate),
    !data.isEmpty, data.count <= 2_000_000, data.count.isMultiple(of: 4),
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
    let buffer = AVAudioPCMBuffer(
      pcmFormat: format, frameCapacity: AVAudioFrameCount(data.count / 4)),
    let dst = buffer.floatChannelData?[0]
  else { throw Failure.invalidAudio }
  buffer.frameLength = buffer.frameCapacity
  _ = data.copyBytes(to: UnsafeMutableRawBufferPointer(start: dst, count: data.count))
  return buffer
}

guard (2...3).contains(CommandLine.arguments.count) else { exit(64) }
/// This one is only here to speak, so it leaves the listening models alone.
let speaksOnly = CommandLine.arguments.last == "speak"
let models = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
/// After an update the Mac can spend minutes preparing the large model. The small one listens
/// until it is ready, and the change happens between two sentences.
var ears: Ears = Small(models)
let better = OSAllocatedUnfairLock<Listener?>(uncheckedState: nil)
let preparing = Task.detached(priority: .userInitiated) {
  guard !speaksOnly, Listener.ready(models) else { return }
  let listener = Listener(models)
  try await listener.begin(names: [])
  better.withLockUnchecked { $0 = listener }
}
/// Reads each sentence a second time, with a more accurate model.
let careful = Careful(models, isNeeded: !speaksOnly)
let resampler = Resampler()
/// True once the large model listens. Waits a moment for it when nobody is talking yet.
@MainActor func upgrade(within limit: Double = 0) async {
  guard ears is Small else { return }
  let start = ProcessInfo.processInfo.systemUptime
  while true {
    if let ready = better.withLockUnchecked({ $0 }) {
      ears = ready
      return
    }
    guard ProcessInfo.processInfo.systemUptime - start < limit, Listener.ready(models) else { return }
    try? await Task.sleep(for: .milliseconds(25))
  }
}
let voice = KokoroAneManager(
  variant: .english, defaultVoice: "af_heart", directory: models, computeUnits: .cpuOnly)
let speaker = Speaker(models)
var loadedOutput = false
var active = false
/// What the last “begin” asked to listen for, so a better model that arrives later knows it too.
var expected = [String]()
while let line = readLine() {
  do {
    let request = try JSONDecoder().decode(Request.self, from: Data(line.utf8))
    switch request.op {
    case "warm", "begin":
      if request.op == "warm" && active {
        try emit(Reply(text: "ready"))
        continue
      }
      await upgrade(within: 1.5)
      expected = request.names ?? expected
      try await ears.begin(names: expected)
      active = request.op == "begin"
      careful.clear()
      resampler.reset()
      await speaker.next()
      if request.who == true, Speaker.ready(models) { Task.detached { try? await speaker.warm() } }
      try emit(Reply(text: "ready", large: !(ears is Small)))
    case "chunk":
      guard active else { throw Failure.badRequest }
      let sound = try pcm(request.samples, rate: request.rate)
      careful.hear(try resampler.convert(sound))
      await speaker.hear(sound)
      let heard = try await ears.hear(sound, quick: request.quick == true, talks: careful.hasVoice)
      try emit(Reply(text: heard.text, ended: heard.ended))
    case "next":
      // Hand over this utterance and keep listening.
      guard active else { throw Failure.badRequest }
      let text = await careful.words(try await ears.next(), names: expected, more: true)
      await speaker.next()
      let small = ears is Small
      await upgrade()
      if small, !(ears is Small) { try await ears.begin(names: expected) }
      try emit(Reply(text: text))
    case "cancel":
      active = false
      careful.clear()
      await ears.reset()
      try emit(Reply(text: "ready"))
    case "finish":
      guard active else { throw Failure.badRequest }
      active = false
      try emit(Reply(text: await careful.words(try await ears.finish(), names: expected, more: false)))
    case "voice":
      // Whose voice the sentence is that the next “next” or “finish” hands over.
      let found = Speaker.ready(models) ? try await speaker.tell() : nil
      try emit(Reply(voice: found?.voice, seconds: found?.seconds))
    case "warmOutput", "speak":
      guard !active else {
        throw Failure.badRequest
      }
      if !loadedOutput {
        guard
          FileManager.default.fileExists(
            atPath: models.appendingPathComponent("kokoro/us_lexicon_cache.json").path),
          FileManager.default.fileExists(
            atPath: models.appendingPathComponent("kokoro-82m-coreml/ANE/af_heart.bin").path)
        else { throw Failure.missingResources }
        try await voice.initialize()
        loadedOutput = true
      }
      if request.op == "warmOutput" {
        try emit(Reply(text: "ready"))
        continue
      }
      guard let text = request.text, (1...400).contains(text.count) else {
        throw Failure.badRequest
      }
      let data = try await voice.synthesize(text: Aloud.text(text))
      try emit(Reply(audio: data))
    default: throw Failure.badRequest
    }
  } catch {
    try? emit(Reply(error: "Speech worker: \(error.localizedDescription)"))
  }
}
