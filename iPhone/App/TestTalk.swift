#if DEBUG && targetEnvironment(simulator)
  import AVFoundation
  import UIKit

  /// Talking for a test in the Simulator: recordings stand in for the microphone and nothing
  /// comes out of the speaker. This isn't in the app on a phone.
  ///
  /// `SWOOP_TEST_SOUNDS` is a folder. Each WAV file put there is said once, by name order, and
  /// `log.txt` there tells what arrived and when.
  enum TestTalk {
    private static let folder = ProcessInfo.processInfo.environment["SWOOP_TEST_SOUNDS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static var isOn: Bool { folder != nil }
    /// Only the one task that talks uses it.
    nonisolated(unsafe) private static var said = Set<String>()
    nonisolated(unsafe) private static var job: Task<Void, Never>?
    private static let lock = NSLock()

    static func begin(_ onSound: @escaping @Sendable (Data) -> Void) {
      guard let folder else { return }
      note("listens")
      job = Task.detached {
        var left = [Float]()
        var next = ContinuousClock.now
        while !Task.isCancelled {
          if left.isEmpty,
            let file = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
              .filter({ $0.pathExtension == "wav" && !said.contains($0.lastPathComponent) }).min(by: { $0.lastPathComponent < $1.lastPathComponent }),
            let audio = try? AVAudioFile(forReading: file), audio.processingFormat.sampleRate == Sound.microphoneRate,
            let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)),
            (try? audio.read(into: buffer)) != nil
          {
            said.insert(file.lastPathComponent)
            left = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            note("says \(file.lastPathComponent)")
          }
          // Quiet between sentences isn't perfectly silent on a real phone either.
          let piece = left.isEmpty ? (0..<1600).map { _ in Float.random(in: -0.0006...0.0006) } : Array(left.prefix(1600))
          left.removeFirst(min(1600, left.count))
          onSound(Sound.data(piece))
          next += .milliseconds(100)
          try? await Task.sleep(until: next)
        }
      }
    }
    /// Holds the device sideways, with `SWOOP_TEST_SIDEWAYS`.
    @MainActor static func turn() {
      guard ProcessInfo.processInfo.environment["SWOOP_TEST_SIDEWAYS"] != nil else { return }
      for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { note("turn: \($0)") }
      }
    }
    /// Presses a button for each file called `talk`, `send` or `stop` that is put in the folder, and tells what changed.
    @MainActor static func press(_ mac: Mac) async {
      guard let folder else { return }
      var last = ""
      // The Simulator can't tap “Open in Swoop?”.
      if let code = try? String(contentsOf: folder.appendingPathComponent("pair"), encoding: .utf8) { mac.pair(code) }
      while !Task.isCancelled {
        for (name, action) in [("talk", mac.startTalking), ("send", mac.sendNow), ("stop", mac.stopTalking)] {
          guard (try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))) != nil else { continue }
          note("press \(name)")
          action()
        }
        let now = "\(mac.voice), \(mac.phase), busy \(mac.isBusy), speaking \(mac.isSpeaking), turns \(mac.turns.count), notice \(mac.notice ?? "none")"
        if now != last { note("is \(now)") }
        last = now
        try? await Task.sleep(for: .milliseconds(50))
      }
    }
    static func end() {
      if job != nil { note("end") }
      job?.cancel()
      job = nil
    }
    static func note(_ text: String) {
      guard let folder else { return }
      let line = Data(String(format: "%.3f ", Date.now.timeIntervalSince1970).utf8) + Data(text.utf8) + Data("\n".utf8)
      lock.withLock {
        let file = folder.appendingPathComponent("log.txt")
        if let handle = try? FileHandle(forWritingTo: file) {
          _ = try? handle.seekToEnd()
          try? handle.write(contentsOf: line)
          try? handle.close()
        } else {
          try? line.write(to: file)
        }
      }
    }
  }
#endif
