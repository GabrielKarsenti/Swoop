import AppKit
import CoreMedia
import Network
import Policy
@preconcurrency import ScreenCaptureKit
import VideoToolbox

/// Sends one display to the phone as HEVC video. Pictures only go out when something on the screen
/// changes, and a slow connection gets fewer and simpler ones instead of late ones.
final class ScreenCast: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  private let connection: NWConnection
  /// Everything below is only touched here.
  private let queue = DispatchQueue(label: "local.swoop.screen", qos: .userInteractive)
  private var stream: SCStream?
  private var encoder: VTCompressionSession?
  private var format: CMFormatDescription?
  private var pace = Pace()
  private var newest: (buffer: CVPixelBuffer, time: CMTime)?
  private var isWaiting = false
  private var wantsWhole = true
  /// How often the newest picture was sent again to sharpen it.
  private var polish = 0
  private var ticker: DispatchSourceTimer?
  private var last = 0.0
  private var over = false
  private(set) var sent = 0
  @MainActor var onEnd: (String) -> Void = { _ in }
  @MainActor private var apps: NSObjectProtocol?
  @MainActor private var generation = 0
  /// The display the phone sees.
  @MainActor private(set) var display: CGDirectDisplayID?

  init(_ connection: NWConnection) { self.connection = connection }

  @MainActor
  func start(display wanted: UInt32?, pixels: Int) async throws {
    generation += 1
    let turn = generation
    await end()
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    let inUse = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    guard
      let display = content.displays.first(where: { $0.displayID == wanted })
        ?? content.displays.first(where: { $0.displayID == inUse?.uint32Value }) ?? content.displays.first
    else { throw Problem("This Mac has no display on.") }
    let filter = Self.filter(display, content)
    let config = SCStreamConfiguration()
    let native = CGFloat(filter.pointPixelScale)
    let size = CGSize(width: CGFloat(display.width) * native, height: CGFloat(display.height) * native)
    let scale = min(1, CGFloat(pixels) / max(size.width, size.height))
    // HEVC wants even sides.
    config.width = Int(size.width * scale) / 2 * 2
    config.height = Int(size.height * scale) / 2 * 2
    config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    config.colorSpaceName = CGColorSpace.sRGB
    config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
    config.showsCursor = true
    config.capturesAudio = false
    config.queueDepth = 4
    let stream = SCStream(filter: filter, configuration: config, delegate: self)
    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
    let encoder = try Self.encoder(config.width, config.height, pace.bitrate)
    queue.sync {
      over = false
      self.stream = stream
      self.encoder = encoder
      (format, newest, isWaiting, wantsWhole, polish) = (nil, nil, false, true, 0)
      startTicking()
    }
    try await stream.startCapture()
    guard turn == generation else { return }
    self.display = display.displayID
    // A password app that opens later stays out too.
    if let apps { NSWorkspace.shared.notificationCenter.removeObserver(apps) }
    apps = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self, turn == self.generation, !Access.allows(.passwordApps),
          let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
          let display = content.displays.first(where: { $0.displayID == display.displayID })
        else { return }
        try? await stream.updateContentFilter(Self.filter(display, content))
      }
    }
  }
  /// The whole display, without password apps unless the user lets Swoop into those.
  private static func filter(_ display: SCDisplay, _ content: SCShareableContent) -> SCContentFilter {
    let hidden = Access.allows(.passwordApps)
      ? [] : content.applications.filter { ActionPolicy.holdsPasswords($0.bundleIdentifier, name: $0.applicationName) }
    return SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
  }
  @MainActor
  func stop() {
    generation += 1
    display = nil
    if let apps { NSWorkspace.shared.notificationCenter.removeObserver(apps) }
    apps = nil
    Task { await end() }
  }
  @MainActor
  private func end() async {
    let old = queue.sync { () -> SCStream? in
      over = true
      ticker?.cancel()
      ticker = nil
      if let encoder { VTCompressionSessionInvalidate(encoder) }
      (encoder, newest) = (nil, nil)
      defer { stream = nil }
      return stream
    }
    try? await old?.stopCapture()
  }
  func redraw() {
    queue.async {
      self.wantsWhole = true
      self.send()
    }
  }

  private static func encoder(_ width: Int, _ height: Int, _ bitrate: Int) throws -> VTCompressionSession {
    var made: VTCompressionSession?
    let options = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
    let status = VTCompressionSessionCreate(
      allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_HEVC, encoderSpecification: options,
      imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &made)
    guard status == noErr, let made else { throw Problem("The video encoder didn’t start (\(status)).") }
    for (key, value) in [
      (kVTCompressionPropertyKey_RealTime, kCFBooleanTrue), (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse),
      (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_HEVC_Main_AutoLevel),
      (kVTCompressionPropertyKey_MaxKeyFrameInterval, 3600 as CFNumber), (kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 600 as CFNumber),
      (kVTCompressionPropertyKey_ExpectedFrameRate, 60 as CFNumber), (kVTCompressionPropertyKey_MaxFrameDelayCount, 0 as CFNumber),
      (kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanFalse),
    ] as [(CFString, CFTypeRef?)] {
      VTSessionSetProperty(made, key: key, value: value)
    }
    limit(made, bitrate)
    VTCompressionSessionPrepareToEncodeFrames(made)
    return made
  }
  private static func limit(_ encoder: VTCompressionSession, _ bitrate: Int) {
    VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
    // At most twice that in any half second.
    VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_DataRateLimits, value: [bitrate / 8, 0.5] as CFArray)
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .screen, !over, let buffer = sample.imageBuffer,
      let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
      let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete
    else { return }
    newest = (buffer, sample.presentationTimeStamp)
    polish = 0
    send()
  }
  private func send() {
    guard !over, let encoder, let newest else { return }
    guard pace.isClear else {
      isWaiting = true
      pace.hold()
      return
    }
    isWaiting = false
    last = ProcessInfo.processInfo.systemUptime
    let whole = wantsWhole
    wantsWhole = false
    let time = CMClockGetTime(CMClockGetHostTimeClock())
    let status = VTCompressionSessionEncodeFrame(
      encoder, imageBuffer: newest.buffer, presentationTimeStamp: time, duration: .invalid,
      frameProperties: whole ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil, infoFlagsOut: nil
    ) { [weak self] status, _, sample in
      guard let self else { return }
      // Not on the queue: the encoder has its own.
      self.queue.async { self.deliver(status, sample) }
    }
    if status != noErr { wantsWhole = true }
  }
  private func deliver(_ status: OSStatus, _ sample: CMSampleBuffer?) {
    guard !over else { return }
    guard status == noErr, let sample, let block = sample.dataBuffer, let data = try? block.dataBytes() else {
      wantsWhole = true
      return
    }
    let notes = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
    let whole = notes?[kCMSampleAttachmentKey_NotSync] as? Bool != true
    var bytes = Data()
    if whole, let now = sample.formatDescription, format.map({ !CFEqual($0, now) }) ?? true {
      format = now
      if let packet = Self.describe(now)?.packet { bytes += packet.data }
    }
    bytes += Packet(.picture, Data([whole ? 1 : 0]) + data).data
    let count = bytes.count
    pace.send(count)
    sent += 1
    connection.send(
      content: bytes,
      completion: .contentProcessed { [weak self] _ in
        guard let self else { return }
        self.queue.async {
          self.pace.arrive(count)
          if self.isWaiting { self.send() }
        }
      })
  }
  static func describe(_ format: CMFormatDescription) -> PictureFormat? {
    var count = 0
    CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
      format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
    var sets = [Data]()
    for n in 0..<count {
      var start: UnsafePointer<UInt8>?
      var size = 0
      guard
        CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
          format, parameterSetIndex: n, parameterSetPointerOut: &start, parameterSetSizeOut: &size, parameterSetCountOut: nil,
          nalUnitHeaderLengthOut: nil) == noErr, let start
      else { return nil }
      sets.append(Data(bytes: start, count: size))
    }
    let size = format.dimensions
    return sets.count < 3 ? nil : PictureFormat(sets: sets, width: Int(size.width), height: Int(size.height))
  }
  /// Ten times a second: fit the connection, and sharpen a picture that has stopped changing.
  private func startTicking() {
    ticker?.cancel()
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
    timer.setEventHandler { [weak self] in
      guard let self, !self.over, let encoder = self.encoder else { return }
      let now = ProcessInfo.processInfo.systemUptime
      if self.pace.adjust(at: now) { Self.limit(encoder, self.pace.bitrate) }
      if self.isWaiting {
        self.send()
      } else if self.newest != nil, self.polish < 4, now - self.last > 0.15 {
        self.polish += 1
        self.send()
      }
    }
    timer.resume()
    ticker = timer
  }
  func stream(_ stream: SCStream, didStopWithError error: any Error) {
    let text = "Your Mac stopped sharing its screen. " + error.localizedDescription
    Task { @MainActor in
      let ours = self.queue.sync { !self.over && self.stream === stream }
      guard ours else { return }
      self.stop()
      self.onEnd(text)
    }
  }
}
