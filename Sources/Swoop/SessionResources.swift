import AppKit
import Policy

@MainActor
extension Session {
  func prepareModels() {
    guard keepWarm, isOpen, !busy else { return }
    expireCache()
    guard preheat == nil else { return }
    preheat = Task {
      defer { if !Task.isCancelled { preheat = nil } }
      // The brain does the thinking, so the big local model only loads when it is needed.
      let local = !canThink
      if !local { brain.warm() }
      async let language: Void = local ? prepare(model) : ()
      async let audio: Void = prepare(voice)
      _ = await (language, audio)
      guard !Task.isCancelled, !busy, keepWarm, isOpen, voice.loaded else { return }
      _ = try? await voice.call(Request(op: "warmOutput"))
    }
  }
  private func prepare(_ worker: Worker) async {
    guard !worker.loaded, !busy, !Task.isCancelled else { return }
    _ = try? await worker.call(Request(op: "warm"))
  }
  func unloadModels() {
    preheat?.cancel()
    preheat = nil
    cacheExpiry?.cancel()
    model.cancel()
    if pursuit == nil { brain.cancel() }
    // The speech model is in use while the mic is on.
    if !recording, flow == nil { voice.cancel() }
  }
  func expireCache() {
    cacheExpiry?.cancel()
    guard !busy else { return }
    guard keepWarm else {
      unloadModels()
      return
    }
    cacheExpiry = Task { [weak self] in
      try? await Task.sleep(for: .seconds(600))
      guard let self, !Task.isCancelled, !self.busy else { return }
      self.unloadModels()
    }
  }
  func stopSharing() {
    watchID = nil
    watchTask?.cancel()
    watchTask = nil
    latest = nil
    pinned = nil
    singleWindow = nil
    live = false
    share = false
  }
  func shareOnce() {
    if share {
      stopSharing()
      return
    }
    guard isOpen, let target, target.eligible, target.valid else { return }
    guard screen else {
      requestScreen()
      return
    }
    do {
      stopSharing()
      if access { singleWindow = try target.window() }
      share = true
    } catch {
      failed = true
      status = error.localizedDescription
    }
  }
  func toggleLive() {
    if live {
      if busy && usingImage { stop() } else { stopSharing() }
      return
    }
    guard isOpen, let target, target.eligible, target.valid else { return }
    guard screen else {
      requestScreen()
      return
    }
    guard access else {
      requestAccess()
      return
    }
    do {
      stopSharing()
      let window = try target.window()
      let id = UUID()
      pinned = window
      watchID = id
      live = true
      recentQA = ""
      failed = false
      watchTask = Task { [weak self] in
        do {
          let start = ProcessInfo.processInfo.systemUptime
          while let self, self.isOpen, self.watchID == id {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime - start < 600 else {
              throw Problem("Live view ended after 10 minutes.")
            }
            let frame = try await ScreenImage.capture(
              target, pinned: window, windowID: self.latest?.windowID)
            guard self.watchID == id, self.isOpen, !Task.isCancelled else { return }
            self.latest = frame
            try await Task.sleep(for: .milliseconds(1250))
          }
        } catch {
          guard let self, self.watchID == id, !Task.isCancelled else { return }
          if self.usingImage { self.stop() } else { self.stopSharing() }
          if !self.busy {
            self.failed = true
            self.status = error.localizedDescription
          }
        }
      }
    } catch {
      stopSharing()
      failed = true
      status = error.localizedDescription
    }
  }
  /// One outstanding frame, pinned to the window selected from the menu.
  /// With `look`, Swoop may take a single picture itself if the user allows that.
  func contextImage(_ current: Target?, fresh: Bool = false, look: Bool = false) async throws
    -> ScreenImage?
  {
    guard live || share else {
      guard look, looks, screen, isOpen, let current, current.pid == target?.pid,
        current.eligible, current.valid
      else { return nil }
      status = "Looking at " + current.name + "…"
      let image = try await ScreenImage.capture(current)
      lastSeen = image.ocr.count
      guard isOpen, target?.pid == current.pid else { throw CancellationError() }
      return image
    }
    guard isOpen, let current, current.pid == target?.pid else { throw Problem("No shared app.") }
    let oneShot = share
    let lock = live ? pinned : singleWindow
    let watch = watchID
    let windowID = latest?.windowID
    if oneShot {
      share = false
      singleWindow = nil
    }
    usingImage = true
    if live, let cached = latest, !fresh,
      ProcessInfo.processInfo.systemUptime - cached.capturedAt < 1.8
    {
      try cached.validate(current)
      return cached
    }
    let frame = try await ScreenImage.capture(current, pinned: lock, windowID: windowID)
    try Task.checkCancellation()
    guard watchID == watch, isOpen, target?.pid == current.pid else { throw CancellationError() }
    return frame
  }
}
