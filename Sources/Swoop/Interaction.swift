import AVFoundation
import AppKit
import Carbon.HIToolbox
import CoreAudio
import Policy

final class Microphone {
  struct Chunk: Sendable {
    /// Where a turn on a call begins and ends, in line with the sound around it.
    enum Mark: Sendable { case begins, ends }
    let data: Data
    let rate: Double
    var mark: Mark?
    init(data: Data, rate: Double) { (self.data, self.rate) = (data, rate) }
    init(_ samples: [Float], rate: Double) { self.init(data: samples.withUnsafeBytes { Data($0) }, rate: rate) }
    var samples: [Float] { data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }
  }
  /// Opening a microphone takes a moment, longer when the Mac is busy. The keys must never wait for it.
  private let queue = DispatchQueue(label: "swoop.microphone", qos: .userInteractive)
  private let lock = NSLock()
  private var current: Opened?
  /// With Bluetooth headphones, listen with the Mac's own mic. Theirs makes speech muddy and
  /// turns music down to phone quality.
  var prefersMac = true
  private var place = (name: "", gain: Float(0))
  /// Which microphone it is, because the same voice is louder in one than in another. Known once it is `ready`.
  var source: String { lock.withLock { place.name } }
  /// The input volume it is set to, in decibels. Other apps change it.
  var gain: Float { lock.withLock { place.gain } }

  /// The sound comes from a call, and nothing here opens a microphone.
  var isFar: Bool { phone != nil }
  /// The call is on this Mac and not on a phone.
  private(set) var isHere = false
  private var phone: AsyncStream<Chunk>.Continuation?
  func far(here: Bool = false) -> AsyncStream<Chunk> {
    stop()
    isHere = here
    let (stream, feed) = AsyncStream<Chunk>.makeStream(bufferingPolicy: .bufferingOldest(480))
    phone = feed
    lock.withLock { place = (here ? "call" : "phone", 0) }
    return stream
  }
  func add(_ chunk: Chunk) { phone?.yield(chunk) }
  func add(_ mark: Chunk.Mark) {
    var chunk = Chunk(data: Data(), rate: 16000)
    chunk.mark = mark
    phone?.yield(chunk)
  }

  /// Returns at once. The sound comes as soon as the microphone is open.
  func start() throws -> AsyncStream<Chunk> {
    stop()
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      throw Problem("Allow Microphone for Swoop.")
    }
    let (stream, feed) = AsyncStream<Chunk>.makeStream(bufferingPolicy: .bufferingOldest(480))
    let prefersMac = prefersMac
    let new = Opened(feed, on: queue) { (prefersMac ? Self.macMic : nil) ?? Self.usual }
    new.onPlace = { [weak self] id in
      let place = (Self.name(of: id), Self.gain(of: id))
      self?.lock.withLock { self?.place = place }
    }
    current = new
    queue.async { new.begin() }
    return stream
  }
  /// Waits until it is open, or says why it isn't.
  func ready() async throws {
    guard let current else { return }
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      queue.async { if let trouble = current.trouble { done.resume(throwing: trouble) } else { done.resume() } }
    }
  }
  func stop() {
    phone?.finish()
    (phone, isHere) = (nil, false)
    guard let old = current else { return }
    current = nil
    queue.async { old.end() }
  }
  deinit { stop() }

  private static var usual: AudioDeviceID? {
    read(kAudioHardwarePropertyDefaultInputDevice, of: AudioObjectID(kAudioObjectSystemObject)).flatMap { $0 == 0 ? nil : $0 }
  }
  private static func read(_ selector: AudioObjectPropertySelector, of id: AudioObjectID) -> UInt32? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
  }
  /// The sound goes to headphones, so a microphone hears none of it.
  static var hasHeadphones: Bool {
    guard let out = read(kAudioHardwarePropertyDefaultOutputDevice, of: AudioObjectID(kAudioObjectSystemObject)) else { return false }
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(out, &address, 0, nil, &size) == noErr, size >= 4 else { return false }
    var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
    guard AudioObjectGetPropertyData(out, &address, 0, nil, &size, &streams) == noErr else { return false }
    return read(kAudioStreamPropertyTerminalType, of: streams[0]) == kAudioStreamTerminalTypeHeadphones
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
  static var macMic: AudioDeviceID? {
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
}

/// A microphone that is on. It reads the device itself: AVAudioEngine takes half a second or more to open one, and now
/// and then stays silent. Everything here happens on `queue`, and the sound arrives on `sound`.
private final class Opened: @unchecked Sendable {
  private let feed: AsyncStream<Microphone.Chunk>.Continuation
  private let queue: DispatchQueue
  private let sound = DispatchQueue(label: "swoop.sound", qos: .userInteractive)
  private let pick: () -> AudioDeviceID?
  var onPlace: ((AudioDeviceID) -> Void)?
  private(set) var trouble: Error?
  private var isOver = false
  private var device = AudioDeviceID(0)
  private var proc: AudioDeviceIOProcID?
  private var watched = [(id: AudioObjectID, address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)]()
  private var turn = 0
  // On `sound`.
  private var samples = [Float]()
  private var rate = 48000.0
  private var heard = false

  init(_ feed: AsyncStream<Microphone.Chunk>.Continuation, on queue: DispatchQueue, pick: @escaping () -> AudioDeviceID?) {
    (self.feed, self.queue, self.pick) = (feed, queue, pick)
  }
  func begin() {
    guard !isOver else { return }
    do { try open() } catch {
      trouble = error
      end()
    }
  }
  func end() {
    guard !isOver else { return }
    isOver = true
    close()
    feed.finish()
  }
  private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }
  private func open() throws {
    let nothing = Problem("Choose a microphone in System Settings → Sound.")
    guard let id = pick() else { throw nothing }
    var format = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    var ask = Self.address(kAudioDevicePropertyStreamFormat, kAudioObjectPropertyScopeInput)
    guard AudioObjectGetPropertyData(id, &ask, 0, nil, &size, &format) == noErr, format.mSampleRate > 0, format.mChannelsPerFrame > 0,
      format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32
    else { throw nothing }
    device = id
    onPlace?(id)
    sound.sync { (samples, rate, heard) = ([], format.mSampleRate, false) }
    let status = AudioDeviceCreateIOProcIDWithBlock(&proc, id, sound) { [weak self] _, input, _, _, _ in self?.take(input) }
    guard status == noErr, proc != nil, AudioDeviceStart(id, proc) == noErr else {
      close()
      throw Problem("The microphone didn’t turn on. Try again.")
    }
    // Headphones that come or go, or another microphone chosen in the middle.
    watch(AudioObjectID(kAudioObjectSystemObject), Self.address(kAudioHardwarePropertyDefaultInputDevice))
    watch(id, Self.address(kAudioDevicePropertyDeviceIsAlive))
    watch(id, Self.address(kAudioDevicePropertyNominalSampleRate))
    let mine = turn
    queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      guard let self, !self.isOver, self.turn == mine, !self.sound.sync(execute: { self.heard }) else { return }
      self.reopen()
    }
  }
  private func watch(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) {
    var address = address
    let mine = turn
    let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      guard let self, self.turn == mine else { return }
      // Several of these come at once, and the new device needs a moment.
      self.queue.asyncAfter(deadline: .now() + 0.3) { if !self.isOver, self.turn == mine { self.reopen() } }
    }
    if AudioObjectAddPropertyListenerBlock(id, &address, queue, block) == noErr { watched.append((id, address, block)) }
  }
  private func reopen() {
    close()
    begin()
  }
  private func close() {
    turn += 1
    for var old in watched { AudioObjectRemovePropertyListenerBlock(old.id, &old.address, queue, old.block) }
    watched = []
    if let proc {
      AudioDeviceStop(device, proc)
      AudioDeviceDestroyIOProcID(device, proc)
    }
    proc = nil
    sound.sync { send() }
  }
  /// The first channel, in pieces of about a tenth of a second.
  private func take(_ input: UnsafePointer<AudioBufferList>) {
    let first = input.pointee.mBuffers
    let channels = Int(first.mNumberChannels)
    guard input.pointee.mNumberBuffers > 0, channels > 0, let data = first.mData else { return }
    let all = data.assumingMemoryBound(to: Float.self)
    let count = Int(first.mDataByteSize) / 4 / channels
    guard count > 0 else { return }
    heard = true
    if channels == 1 {
      samples.append(contentsOf: UnsafeBufferPointer(start: all, count: count))
    } else {
      for n in 0..<count { samples.append(all[n * channels]) }
    }
    if Double(samples.count) >= rate * 0.1 { send() }
  }
  private func send() {
    guard !samples.isEmpty else { return }
    feed.yield(Microphone.Chunk(samples, rate: rate))
    samples.removeAll(keepingCapacity: true)
  }
}

final class Shortcuts {
  var onOpen: (() -> Void)?
  var onVoice: (() -> Void)?
  var onHide: (() -> Void)?
  /// One Escape. What runs goes on.
  var onEscape: (() -> Void)?
  /// Swoop works on something, on the screen or off it.
  var works: (() -> Bool)?
  /// The same, and nobody is typing to it.
  var isBusy: (() -> Bool)?
  /// True while the mic is on, when Escape is shared with the app in front.
  var isListening: (() -> Bool)?
  /// Control opens and closes Swoop. With Option it turns on the mic while both are held.
  var onControl: ((TalkKeys.Action) -> Void)?
  /// What Swoop is doing right now, which decides what the key means.
  var place: (() -> TalkKeys.Place)?
  /// A key from the keyboard, when the user lets Swoop learn from typing.
  var onKey: ((NSEvent) -> Void)?
  var learnsKeys: (() -> Bool)?
  private(set) var control = TalkKeys()
  private var controlWatch: Timer?
  private var controlDown = 0.0
  /// The keyboard itself says so. The checks have no hand on it.
  var isPressed = {
    [kVK_Control, kVK_RightControl].contains { CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0)) }
      || CGEventSource.flagsState(.hidSystemState).contains(.maskControl)
  }
  private var escapeTaken = false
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
    #if LAB
      // The installed Swoop has the keyboard. A test copy next to it would do everything twice.
      paused = true
    #endif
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
  func forgetControl() {
    control = TalkKeys()
    controlWatch?.invalidate()
  }
  private func act(_ action: TalkKeys.Action) {
    guard action != .none else { return }
    RunLoop.main.perform(inModes: [.common, .eventTracking, .modalPanel]) { [weak self] in
      self?.onControl?(action)
    }
  }
  /// When the finger moved, not when Swoop got to it.
  static func time(of event: CGEvent) -> Double {
    let now = ProcessInfo.processInfo.systemUptime
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    let stamp = Double(event.timestamp)
    // In nanoseconds, or in ticks of the processor's clock, depending on where the event comes from.
    return [stamp / 1e9, stamp * Double(base.numer) / Double(max(1, base.denom)) / 1e9].first { $0 <= now && now - $0 < 5 } ?? now
  }
  /// Since Control went down.
  private func happened(_ types: [CGEventType]) -> Bool {
    let ago = ProcessInfo.processInfo.systemUptime - controlDown
    return types.contains { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) <= ago }
  }

  /// Control, alone or with Option, and Escape while Swoop listens. They are modifiers to macOS, and nothing of them is
  /// ever taken from the app in front.
  private func handleControl(_ type: CGEventType, _ event: CGEvent, code: Int) -> Bool {
    // Swoop presses keys itself while the person holds Control, and so do other apps. Only the hand counts.
    guard event.getIntegerValueField(.eventSourceUnixProcessID) == 0 else {
      // After a shortcut of Swoop's own, macOS no longer says whether the real key is down.
      if type == .flagsChanged { controlWatch?.invalidate() }
      return false
    }
    let now = Self.time(of: event)
    let place = place?() ?? .away
    if type == .flagsChanged {
      let down = event.flags.contains(.maskControl)
      if down, !control.isDown, IsSecureEventInputEnabled() { return false }
      let others = !event.flags.intersection([.maskCommand, .maskShift, .maskSecondaryFn]).isEmpty
      if down, !control.isDown {
        controlDown = now
        watchControl()
      } else if !down, !control.talking, happened([.leftMouseDown, .rightMouseDown, .scrollWheel]) {
        // Control with a click isn't a tap.
        act(control.otherKey(at: now))
      }
      act(control.change(control: down, option: event.flags.contains(.maskAlternate), others: others, place: place, busy: isBusy?() == true, at: now))
      return false
    }
    if code == kVK_Escape {
      if type == .keyUp, escapeTaken {
        escapeTaken = false
        return true
      }
      guard type == .keyDown else { return false }
      if escapeTaken, event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
      escapeTaken = false
      // Control may be down because they are talking.
      let others: CGEventFlags = control.talking ? [.maskCommand, .maskShift, .maskAlternate] : [.maskCommand, .maskControl, .maskShift, .maskAlternate]
      guard event.flags.intersection(others).isEmpty else {
        act(control.otherKey(at: now))
        return false
      }
      let action = control.escape(place: place, at: now)
      act(action)
      escapeTaken = action == .type
      if escapeTaken { global.sawEscape(at: ProcessInfo.processInfo.systemUptime) }
      return escapeTaken
    }
    if type == .keyDown { act(control.otherKey(at: now)) }
    return false
  }
  /// A key-up can get lost, for example at a password prompt. The mic must not stay on then.
  private func watchControl() {
    controlWatch?.invalidate()
    var gone = 0
    let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] timer in
      guard let self, self.control.isDown else {
        timer.invalidate()
        return
      }
      gone = self.isPressed() ? 0 : gone + 1
      guard gone > 2 else { return }
      timer.invalidate()
      self.act(self.control.change(control: false, place: self.place?() ?? .away, at: ProcessInfo.processInfo.systemUptime))
    }
    RunLoop.main.add(timer, forMode: .common)
    controlWatch = timer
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
    case .hide, .stop: onHide?()
    case .leave: onEscape?()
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
    if handleControl(type, event, code: code) { return true }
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
      relaxed: panel?.isKeyWindow != true && isListening?() == true, works: works?() == true,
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
      repeated: event.isARepeat, visible: true, works: works?() == true, at: event.timestamp, fallback: Self.commandSides)
    // The box is gone after the first Escape, so only the global one sees the second.
    if action == .leave { global.sawEscape(at: ProcessInfo.processInfo.systemUptime) }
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
