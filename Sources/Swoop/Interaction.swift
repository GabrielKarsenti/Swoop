import AVFoundation
import AppKit
import Carbon.HIToolbox
import Policy

final class Microphone {
  struct Chunk: Sendable {
    let data: Data
    let rate: Double
    /// Loudness, to tell talking from silence.
    var level: Float {
      data.withUnsafeBytes { raw in
        let samples = raw.bindMemory(to: Float.self)
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
      }
    }
  }
  private var engine: AVAudioEngine?
  private var continuation: AsyncStream<Chunk>.Continuation?
  private var changes: NSObjectProtocol?
  func start() throws -> AsyncStream<Chunk> {
    stop()
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      throw Problem("Allow Microphone for Swoop.")
    }
    let (stream, feed) = AsyncStream<Chunk>.makeStream(bufferingPolicy: .bufferingOldest(480))
    continuation = feed
    do { try open(feed) } catch {
      stop()
      throw error
    }
    return stream
  }
  private func open(_ feed: AsyncStream<Chunk>.Continuation) throws {
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.channelCount > 0, format.sampleRate > 0, format.commonFormat == .pcmFormatFloat32,
      !format.isInterleaved
    else { throw Problem("Choose a microphone in System Settings → Sound.") }
    let rate = format.sampleRate
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(rate * 0.12), format: format) {
      buffer, _ in
      guard let ptr = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
      feed.yield(Chunk(data: Data(bytes: ptr, count: Int(buffer.frameLength) * 4), rate: rate))
    }
    self.engine = engine
    // Connecting headphones stops the engine. Reopen it so a long session keeps hearing.
    changes = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in
      guard let self, let feed = self.continuation else { return }
      self.close()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        guard self.continuation != nil, self.engine == nil else { return }
        do { try self.open(feed) } catch { self.stop() }
      }
    }
    try engine.start()
  }
  private func close() {
    if let changes { NotificationCenter.default.removeObserver(changes) }
    changes = nil
    if let engine {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
    }
    engine = nil
  }
  func stop() {
    close()
    continuation?.finish()
    continuation = nil
  }
  deinit { stop() }
}

final class Shortcuts {
  var onOpen: (() -> Void)?
  var onVoice: (() -> Void)?
  var onHide: (() -> Void)?
  /// True while the mic is on, when Escape is shared with the app in front.
  var isListening: (() -> Bool)?
  private weak var panel: NSWindow?
  private var monitor: Any?
  private var local = PanelChord()
  private var global = ShortcutFilter()
  private var panelFilter = ShortcutFilter()
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private var paused = false
  var available: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

  func install(for window: NSWindow) {
    panel = window
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
      self?.handleLocal(event) == true ? nil : event
    }
  }

  // Side-specific shortcuts require event flags. Reserve only the accepted
  // key press. Never intercept the global Space key or register an all-Command shortcut.
  func refreshGlobal(retry: Bool = false) {
    if retry { paused = false }
    guard !paused else { return }
    guard AXIsProcessTrusted() else {
      removeGlobal()
      return
    }
    if available { return }
    removeGlobal()
    let mask = [CGEventType.keyDown, .keyUp].reduce(CGEventMask(0)) {
      $0 | (CGEventMask(1) << $1.rawValue)
    }
    guard
      let port = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
        eventsOfInterest: mask,
        callback: { _, type, event, ref in
          guard let ref else { return Unmanaged.passUnretained(event) }
          let owner = Unmanaged<Shortcuts>.fromOpaque(ref).takeUnretainedValue()
          return owner.handleGlobal(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return }
    tap = port
    source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
    if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    CGEvent.tapEnable(tap: port, enable: true)
  }

  private func removeGlobal() {
    if let tap { CFMachPortInvalidate(tap) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    source = nil
    tap = nil
    resetGlobal()
  }

  func resetGlobal() { global.reset() }
  func resetPanel() {
    local.reset()
    panelFilter.reset()
  }

  static func commandSides() -> ShortcutFilter.Sides {
    .init(
      left: CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Command)),
      right: CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_RightCommand)))
  }

  private func perform(_ action: ShortcutFilter.Action) -> Bool {
    switch action {
    case .pass: return false
    case .consume: return true
    case .type: onOpen?()
    case .hide: onHide?()
    }
    return true
  }

  // Also used by --check-shortcuts with in-process CGEvent fixtures. That check
  // calls this boundary directly, never posting generated events to the Mac.
  func handleGlobal(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      resetGlobal()
      if type == .tapDisabledByUserInput {
        paused = true
      } else if let tap, AXIsProcessTrusted() {
        CGEvent.tapEnable(tap: tap, enable: true)
      }
      return false
    }
    guard type == .keyDown || type == .keyUp else { return false }
    let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
    guard code == kVK_ANSI_S || code == kVK_ANSI_X || code == kVK_Escape else { return false }
    if IsSecureEventInputEnabled() {
      resetGlobal()
      return false
    }
    let action = global.receive(
      code: code, down: type == .keyDown, flags: event.flags,
      repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
      visible: panel?.isVisible == true,
      relaxed: panel?.isKeyWindow != true && isListening?() == true,
      at: ProcessInfo.processInfo.systemUptime, fallback: Self.commandSides)
    guard action != .pass else { return false }
    if action != .consume {
      // Return promptly to the event tap, including while a context menu tracks.
      RunLoop.main.perform(inModes: [.common, .eventTracking, .modalPanel]) { [weak self] in
        _ = self?.perform(action)
      }
    }
    return true
  }

  private func handleLocal(_ event: NSEvent) -> Bool {
    guard let panel, panel.isVisible else {
      resetPanel()
      return false
    }
    let flags = event.cgEvent?.flags ?? CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
    let action = panelFilter.receive(
      code: Int(event.keyCode), down: event.type == .keyDown, flags: flags,
      repeated: event.isARepeat, visible: true, fallback: Self.commandSides)
    if perform(action) { return true }
    // Local fallbacks work in the field editor and in the approval popover
    // even before macOS grants system-wide Accessibility.
    guard panel.isKeyWindow, event.window == nil || event.window === panel else {
      local.reset()
      return false
    }
    if let editor = panel.firstResponder as? NSTextView, !editor.string.isEmpty {
      local.reset()
      return false
    }
    let key: PanelChord.Key
    switch Int(event.keyCode) {
    case kVK_Space: key = .space
    case kVK_ANSI_S: key = .s
    case kVK_ANSI_E: key = .e
    default: key = .other
    }
    let modified = !event.modifierFlags.intersection([
      .command, .control, .option, .shift, .function,
    ]).isEmpty
    switch local.receive(
      key, down: event.type == .keyDown, modified: modified, repeated: event.isARepeat)
    {
    case .pass: return false
    case .consume: return true
    case .space, .spaceThenPass:
      if let editor = panel.firstResponder as? NSTextView, editor.isEditable {
        editor.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
      }
      return key == .space
    case .voice:
      onVoice?()
      return true
    case .hide:
      onHide?()
      return true
    }
  }
  deinit {
    removeGlobal()
    if let monitor { NSEvent.removeMonitor(monitor) }
  }
}
