import AVFoundation
import Observation
import UIKit
import os

/// The Mac's screen, live.
@MainActor
@Observable
final class ScreenFeed {
  enum Phase: Equatable { case off, starting, live, trouble(String) }
  private(set) var phase = Phase.off
  /// Width by height of the Mac's display.
  private(set) var size = CGSize(width: 16, height: 10)
  /// Counts the presses. The Mac's cursor may be somewhere else after each one.
  private(set) var moves = 0
  /// What waits for a yes on that screen.
  private(set) var ask: ScreenAsk?
  @ObservationIgnored let canvas = ScreenCanvas()
  #if DEBUG && targetEnvironment(simulator)
    /// The controls over a gray Mac, to look at without one.
    func pretend(_ ask: ScreenAsk? = nil) {
      canvas.backgroundColor = .darkGray
      (phase, self.ask) = (.live, ask)
    }
  #endif
  @ObservationIgnored private var job: Task<Void, Never>?
  @ObservationIgnored private(set) var pictures = 0
  @ObservationIgnored private var wire: Wire?
  /// ⌘ and its neighbours, while they are held for the next press.
  var keys = Set<HeldKey>()
  /// The finger has hold of something on the Mac.
  @ObservationIgnored var onHolding: () -> Void = {}
  /// Says why a press wasn’t made.
  @ObservationIgnored var onNotice: (String) -> Void = { _ in }

  func start(_ pairing: Pairing, as device: Device, display: UInt32?) {
    job?.cancel()
    phase = .starting
    job = Task { [weak self] in
      var tries = 0
      while !Task.isCancelled {
        do {
          try await self?.watch(pairing, device, display) { tries = 0 }
        } catch let trouble as Trouble {
          if !Task.isCancelled { self?.phase = .trouble(trouble.text) }
          return
        } catch {
          guard !Task.isCancelled, let self else { return }
          tries += 1
          guard tries < 4 else {
            self.phase = .trouble(error.localizedDescription)
            return
          }
          self.phase = .starting
          try? await Task.sleep(for: .seconds(Double(tries)))
        }
      }
    }
  }
  func stop() {
    job?.cancel()
    job = nil
    (phase, ask) = (.off, nil)
    keys = []
    canvas.clear()
  }
  /// Only on a picture that is live, so nobody presses what isn’t there any more.
  func press(_ press: Press) {
    guard phase == .live else { return }
    moves += 1
    var press = press
    press.keys = held
    wire?.send(.press(press))
  }
  private var held: [HeldKey]? { keys.isEmpty ? nil : HeldKey.allCases.filter(keys.contains) }
  func finger(_ finger: Finger) {
    // What came down has to come up again, whatever happened to the picture.
    guard phase == .live || finger.phase == .up || finger.phase == .cancel else { return }
    if finger.phase == .down, finger.way == .carry { moves += 1 }
    var finger = finger
    finger.keys = held
    wire?.send(.finger(finger))
  }
  func swipe(_ swipe: Swipe) {
    guard phase == .live else { return }
    moves += 1
    wire?.send(.swipe(swipe))
  }
  /// The same for what is typed, so it always goes where the person can see it.
  func type(_ typed: Typed) {
    if phase == .live { wire?.send(.type(typed)) }
  }
  func key(_ name: String) {
    if phase == .live { wire?.send(.key(name)) }
  }
  /// Their own finger on Approve or Deny.
  func decide(_ ask: ScreenAsk, _ yes: Bool) {
    guard phase == .live, self.ask == ask else { return }
    wire?.send(.decide(ask.id, yes))
    self.ask = nil
  }
  /// Out of the way without an answer, until something else waits.
  func putAway(_ ask: ScreenAsk) { if self.ask == ask { self.ask = nil } }
  private func watch(_ pairing: Pairing, _ device: Device, _ display: UInt32?, onLive: () -> Void) async throws {
    let (wire, _) = try await Wire.connect(pairing, .screen, as: device)
    self.wire = wire
    defer {
      wire.close()
      if self.wire === wire { (self.wire, ask) = (nil, nil) }
    }
    let painter = Painter(canvas.renderer) { wire.send(.redraw) }
    // Sharp enough to zoom in, and lighter where data costs money.
    wire.send(.watch(pixels: wire.isExpensive ? 1600 : 3024, display: display))
    // A busy Mac can lose the start. Asking again beats waiting for a picture that never comes.
    let patience = Task { [weak self] in
      try await Task.sleep(for: .seconds(5))
      if self?.phase != .live { wire.send(.redraw) }
      try await Task.sleep(for: .seconds(10))
      if self?.phase != .live { wire.close() }
    }
    defer { patience.cancel() }
    try await withTaskCancellationHandler {
      for try await packet in wire.packets {
        // Pictures that had already arrived when it was stopped would bring the screen back.
        try Task.checkCancellation()
        if let format = PictureFormat(packet) {
          size = CGSize(width: format.width, height: format.height)
          painter.use(format)
        } else if packet.kind == .picture {
          guard painter.paint(packet.body) else { continue }
          pictures += 1
          #if DEBUG && targetEnvironment(simulator)
            TestTalk.note("picture \(packet.body.count)\(packet.body.first == 1 ? " whole" : "") \(Int(size.width))x\(Int(size.height))")
          #endif
          if phase != .live {
            phase = .live
            onLive()
          }
        } else if case .trouble(let text) = packet.fromMac {
          throw Trouble(text)
        } else if case .unpressed(let why) = packet.fromMac {
          onNotice(why)
        } else if case .asks(let new) = packet.fromMac {
          ask = new
        } else if packet.fromMac == .holding {
          onHolding()
        }
      }
    } onCancel: {
      wire.close()
    }
  }
}

/// Puts HEVC pictures on the screen as soon as they arrive.
@MainActor
private final class Painter {
  private let renderer: AVSampleBufferVideoRenderer
  private let redraw: () -> Void
  private var format: CMVideoFormatDescription?
  /// A picture that builds on one that never came can't be shown.
  private var needsWhole = true

  init(_ renderer: AVSampleBufferVideoRenderer, redraw: @escaping () -> Void) {
    (self.renderer, self.redraw) = (renderer, redraw)
    renderer.flush()
  }
  func use(_ description: PictureFormat) {
    let sets = description.sets.map { [UInt8]($0) }
    var made: CMVideoFormatDescription?
    let pointers = sets.map { set in
      let copy = UnsafeMutablePointer<UInt8>.allocate(capacity: set.count)
      copy.initialize(from: set, count: set.count)
      return copy
    }
    defer { pointers.forEach { $0.deallocate() } }
    CMVideoFormatDescriptionCreateFromHEVCParameterSets(
      allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers.map { UnsafePointer($0) },
      parameterSetSizes: sets.map(\.count), nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &made)
    format = made
    needsWhole = true
  }
  func paint(_ body: Data) -> Bool {
    let isWhole = body.first == 1
    if renderer.requiresFlushToResumeDecoding || renderer.status == .failed {
      renderer.flush()
      if !needsWhole, !isWhole { redraw() }
      needsWhole = true
    }
    guard let format, isWhole || !needsWhole, body.count > 1 else { return false }
    let data = body.dropFirst()
    var block: CMBlockBuffer?
    guard
      CMBlockBufferCreateWithMemoryBlock(
        allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
        dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
      data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count) }) == noErr
    else { return false }
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
    var size = data.count
    var sample: CMSampleBuffer?
    guard
      CMSampleBufferCreateReady(
        allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample
    else { return false }
    if let notes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
      notes.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
      if !isWhole { notes.first?[kCMSampleAttachmentKey_NotSync] = true }
    }
    renderer.enqueue(sample)
    needsWhole = false
    return true
  }
}

/// The view the pictures are drawn in. There is one, and it moves with the layout.
final class ScreenCanvas: UIView {
  override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
  private var video: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
  var renderer: AVSampleBufferVideoRenderer { video.sampleBufferRenderer }
  init() {
    super.init(frame: .zero)
    video.videoGravity = .resizeAspect
    backgroundColor = .black
    isAccessibilityElement = true
    accessibilityLabel = String(localized: "Your Mac’s screen")
  }
  required init?(coder: NSCoder) { nil }
  func clear() { renderer.flush(removingDisplayedImage: true) }
}
