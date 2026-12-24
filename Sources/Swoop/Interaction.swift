import AVFoundation
import AppKit
import Carbon.HIToolbox
import Policy

final class Microphone {
  struct Chunk: Sendable {
    let data: Data
    let rate: Double
    init(data: Data, rate: Double) { (self.data, self.rate) = (data, rate) }
    init(_ samples: [Float], rate: Double) { self.init(data: samples.withUnsafeBytes { Data($0) }, rate: rate) }
    var samples: [Float] { data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }
  }
  private var engine: AVAudioEngine?
  private var continuation: AsyncStream<Chunk>.Continuation?
  private var changes: NSObjectProtocol?
  /// With Bluetooth headphones, listen with the Mac's own mic. Theirs makes speech muddy and
  /// turns music down to phone quality.
  var prefersMac = true
  /// Which microphone it is, because the same voice is louder in one than in another.
  private(set) var source = ""
  /// The input volume it is set to, in decibels. Other apps change it.
  private(set) var gain: Float = 0
  /// The sound comes from a phone, and this Mac's own microphone stays off.
  private(set) var isFar = false
  func far() -> AsyncStream<Chunk> {
    stop()
    let (stream, feed) = AsyncStream<Chunk>.makeStream(bufferingPolicy: .bufferingOldest(480))
    continuation = feed
    isFar = true
    source = "phone"
    gain = 0
    return stream
  }
  func add(_ chunk: Chunk) {
    if isFar { continuation?.yield(chunk) }
  }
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
    if prefersMac, let mac = Self.macMic { try? input.auAudioUnit.setDeviceID(mac) }
    source = Self.name(of: input.auAudioUnit.deviceID)
    gain = Self.gain(of: input.auAudioUnit.deviceID)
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
  private static func read(_ selector: AudioObjectPropertySelector, of id: AudioObjectID) -> UInt32? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
  }
  private static func gain(of id: AudioObjectID) -> Float {
    for element in [kAudioObjectPropertyElementMain, 1] {
      var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyVolumeDecibels, mScope: kAudioObjectPropertyScopeInput, mElement: element)
      var level: Float32 = 0
      var size = UInt32(MemoryLayout<Float32>.size)
      if AudioObjectGetPropertyData(id, &address, 0, nil, &size, &level) == noErr, level.isFinite { return level }
    }
    return 0
  }
  private static func name(of id: AudioObjectID) -> String {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var name: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name)
    return status == noErr ? name?.takeRetainedValue() as String? ?? "" : ""
  }
  /// The built-in mic, only when the chosen one is Bluetooth.
  private static var macMic: AudioDeviceID? {
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard let chosen = read(kAudioHardwarePropertyDefaultInputDevice, of: system),
      let kind = read(kAudioDevicePropertyTransportType, of: chosen),
      [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(kind)
    else { return nil }
    let found = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.microphone], mediaType: .audio, position: .unspecified
    ).devices.first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) }
    guard let name = found?.uniqueID as CFString? else { return nil }
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = withUnsafePointer(to: name) {
      AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
    }
    return status == noErr && id != 0 ? id : nil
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
    isFar = false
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
  /// Fn and Control: dictate, ask, and move between typing to Swoop and talking to it.
  var onFlow: ((TalkKeys.Action) -> Void)?
  var usesFn: (() -> Bool)?
  /// What Swoop is doing right now, which decides what those keys mean.
  var place: (() -> TalkKeys.Place)?
  /// A dictation is still being cleaned up, or about to be sent.
  var isFlowing: (() -> Bool)?
  var canRepeat: (() -> Bool)?
  var onRepeat: (() -> Void)?
  /// A key from the keyboard, when the user lets Swoop learn from typing.
  var onKey: ((NSEvent) -> Void)?
  var learnsKeys: (() -> Bool)?
  private(set) var fn = TalkKeys()
  private var fnClock: Timer?
  private var fnTaken = false
  private var controlDown = 0.0
  private var escapeTaken = false
  private var spaceTaken = false
  private var fnWatch: Timer?
  private weak var panel: NSWindow?
  private var monitor: Any?
  private var local = PanelChord()
  private var global = ShortcutFilter()
  private var panelFilter = ShortcutFilter()
  var opener: ShortcutFilter.Opener {
    get { global.opener }
    set { (global.opener, panelFilter.opener) = (newValue, newValue) }
  }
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
  // key press. Never intercept a plain Space or register an all-Command shortcut.
  func refreshGlobal(retry: Bool = false) {
    if retry { paused = false }
    guard !paused else { return }
    guard AXIsProcessTrusted() else {
      removeGlobal()
      return
    }
    if available { return }
    removeGlobal()
    let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) {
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
  /// Dictation ended without the key, for example with the button.
  func endFn() {
    fn.ended()
    fnClock?.invalidate()
  }
  private func act(_ action: TalkKeys.Action) {
    watchClock()
    guard action != .none else { return }
    RunLoop.main.perform(inModes: [.common, .eventTracking, .modalPanel]) { [weak self] in
      self?.onFlow?(action)
    }
  }
  /// One tap or two only shows a moment later.
  private func watchClock() {
    fnClock?.invalidate()
    guard let due = fn.deadline else { return }
    let timer = Timer(timeInterval: max(0.001, due - ProcessInfo.processInfo.systemUptime + 0.004), repeats: false) { [weak self] _ in
      guard let self else { return }
      self.act(self.fn.tick(at: ProcessInfo.processInfo.systemUptime))
    }
    RunLoop.main.add(timer, forMode: .common)
    fnClock = timer
  }

  /// Fn is the key next to Control. macOS sends it as a modifier, and some keyboards add key 179,
  /// which opens the emoji picker.
  private func handleFn(_ type: CGEventType, _ event: CGEvent, code: Int) -> Bool {
    let now = ProcessInfo.processInfo.systemUptime
    let place = place?() ?? .away
    if type == .flagsChanged {
      if code == kVK_Control || code == kVK_RightControl {
        guard usesFn?() == true, !IsSecureEventInputEnabled() else { return false }
        let others = !event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskSecondaryFn]).isEmpty
        let down = event.flags.contains(.maskControl)
        // Control with a click or the scroll wheel isn't a tap either.
        if down {
          controlDown = now
        } else if [CGEventType.leftMouseDown, .rightMouseDown, .scrollWheel].contains(where: {
          CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) <= now - controlDown
        }) {
          act(fn.otherKey(at: now))
          return false
        }
        act(fn.control(down: down, alone: !others, place: place, at: now))
        return false
      }
      guard code == kVK_Function else {
        // Command, Shift or Option: whatever Control was doing, it isn't a tap.
        if fn.deadline != nil, event.flags.contains(.maskControl) { act(fn.otherKey(at: now)) }
        return false
      }
      let down = event.flags.contains(.maskSecondaryFn)
      if down {
        guard !IsSecureEventInputEnabled(), usesFn?() == true else { return false }
        let others = !event.flags.intersection([.maskCommand, .maskShift, .maskAlternate]).isEmpty
        act(fn.press(down: true, others: others, control: event.flags.contains(.maskControl), place: place, at: now))
        fnTaken = !others
        if fn.held { watchFn() }
        return fnTaken
      }
      act(fn.press(down: false, place: place, at: now))
      defer { fnTaken = false }
      return fnTaken
    }
    if code == 179 { return usesFn?() == true }
    if code == kVK_Escape {
      if type == .keyUp, escapeTaken {
        escapeTaken = false
        return true
      }
      guard type == .keyDown else { return false }
      if escapeTaken, event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
      escapeTaken = false
      guard event.flags.intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate]).isEmpty else { return false }
      let action = !fn.listening && isFlowing?() == true ? .cancel : fn.escape(place: place)
      guard action != .none else { return false }
      escapeTaken = true
      act(action)
      return true
    }
    // Space while Fn is held keeps a dictation going, or ends one, and isn't typed.
    if code == kVK_Space, fnTaken || spaceTaken {
      if type == .keyUp {
        defer { spaceTaken = false }
        return spaceTaken
      }
      if spaceTaken { return true }
      let action = fn.space(at: now)
      act(action)
      spaceTaken = action != .cancel
      return spaceTaken
    }
    if type == .keyDown { act(fn.otherKey(at: now)) }
    // Control-Command-V types the last dictation again.
    if code == kVK_ANSI_V, event.flags.intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate]) == [.maskCommand, .maskControl],
      canRepeat?() == true
    {
      if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
        RunLoop.main.perform(inModes: [.common]) { [weak self] in self?.onRepeat?() }
      }
      return true
    }
    return false
  }
  /// A key-up can get lost, for example at a password prompt. The mic must not stay on then.
  private func watchFn() {
    fnWatch?.invalidate()
    var gone = 0
    fnWatch = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] timer in
      guard let self, self.fn.held else {
        timer.invalidate()
        return
      }
      let down = CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_Function))
        || CGEventSource.flagsState(.hidSystemState).contains(.maskSecondaryFn)
      gone = down ? 0 : gone + 1
      guard gone > 2 else { return }
      timer.invalidate()
      self.fnTaken = false
      self.act(self.fn.press(down: false, place: self.place?() ?? .away, at: ProcessInfo.processInfo.systemUptime))
    }
  }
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
    guard type == .keyDown || type == .keyUp || type == .flagsChanged else { return false }
    let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
    // Typed text that comes from an app, Swoop included, has a process behind it.
    if type == .keyDown, learnsKeys?() == true, event.getIntegerValueField(.eventSourceUnixProcessID) == 0,
      event.getIntegerValueField(.keyboardEventAutorepeat) == 0, !IsSecureEventInputEnabled(), let copy = event.copy()
    {
      RunLoop.main.perform(inModes: [.common]) { [weak self] in
        if let key = NSEvent(cgEvent: copy) { self?.onKey?(key) }
      }
    }
    // An Escape that Swoop presses for the person isn't meant for Swoop.
    if code == kVK_Escape, type != .flagsChanged,
      event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(ProcessInfo.processInfo.processIdentifier)
    {
      return false
    }
    if handleFn(type, event, code: code) { return true }
    guard type != .flagsChanged else { return false }
    guard ShortcutFilter.watches(code) else { return false }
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
