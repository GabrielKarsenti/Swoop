import AVFoundation
import CoreML
import FluidAudio
import Foundation

struct Request: Decodable {
  let op: String
  let text: String?
  let samples: Data?
  let rate: Double?
}
struct Reply: Encodable {
  var text: String?
  var audio: Data?
  var ended: Bool?
  var error: String?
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

guard CommandLine.arguments.count == 2 else { exit(64) }
let models = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let config = MLModelConfiguration()
config.computeUnits = .cpuOnly
let recognizer = StreamingEouAsrManager(
  configuration: config, chunkSize: .ms160, eouDebounceMs: 480)
let voice = KokoroAneManager(
  variant: .english, defaultVoice: "af_heart", directory: models, computeUnits: .cpuOnly)
var loadedInput = false
var loadedOutput = false
var active = false
while let line = readLine() {
  do {
    let request = try JSONDecoder().decode(Request.self, from: Data(line.utf8))
    switch request.op {
    case "warm", "begin":
      if request.op == "warm" && active {
        try emit(Reply(text: "ready"))
        continue
      }
      if !loadedInput {
        try await recognizer.loadModels(from: models.appendingPathComponent("eou/160ms"))
        loadedInput = true
      }
      await recognizer.reset()
      active = request.op == "begin"
      try emit(Reply(text: "ready"))
    case "chunk":
      guard active else { throw Failure.badRequest }
      _ = try await recognizer.process(audioBuffer: pcm(request.samples, rate: request.rate))
      try emit(
        Reply(text: await recognizer.getPartialTranscript(), ended: await recognizer.eouDetected))
    case "next":
      // Hand over this utterance and keep listening. Audio since the pause is replayed.
      guard active else { throw Failure.badRequest }
      let text = await recognizer.getPartialTranscript()
      try await recognizer.rearm(keepTranscript: false)
      try emit(Reply(text: text))
    case "cancel":
      active = false
      if loadedInput { await recognizer.reset() }
      try emit(Reply(text: "ready"))
    case "finish":
      guard active else { throw Failure.badRequest }
      active = false
      await recognizer.injectSilence(0.32)
      try await recognizer.processBufferedAudio()
      let result = try await recognizer.finish()
      await recognizer.reset()
      try emit(Reply(text: result))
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
      let data = try await voice.synthesize(text: text)
      try emit(Reply(audio: data))
    default: throw Failure.badRequest
    }
  } catch {
    try? emit(Reply(error: "Speech worker: \(error.localizedDescription)"))
  }
}
