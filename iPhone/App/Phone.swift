import AVFoundation
import CallKit
import UIKit

/// Makes a call to the Mac a real iPhone call: it shows on the Lock Screen and in the Dynamic
/// Island, goes on in the background, and other calls and AirPods work with it.
@MainActor
final class Phone: NSObject {
  private let provider: CXProvider
  private let controller = CXCallController()
  private var call: UUID?
  /// Without CallKit, as in the Simulator, the app runs the call by itself.
  private var isPlain = false
  var onAudio: (Bool) -> Void = { _ in }
  var onMute: (Bool) -> Void = { _ in }
  var onEnd: () -> Void = {}

  override init() {
    let configuration = CXProviderConfiguration()
    configuration.maximumCallGroups = 1
    configuration.maximumCallsPerCallGroup = 1
    configuration.supportsVideo = false
    configuration.supportedHandleTypes = [.generic]
    configuration.includesCallsInRecents = false
    configuration.iconTemplateImageData = UIImage(systemName: "paperplane.fill")?.pngData()
    provider = CXProvider(configuration: configuration)
    super.init()
    provider.setDelegate(self, queue: .main)
  }
  func start(_ mac: String) async throws {
    let id = UUID()
    call = id
    isPlain = false
    let action = CXStartCallAction(call: id, handle: CXHandle(type: .generic, value: mac))
    #if targetEnvironment(simulator)
      try plain()
    #else
      do {
        try await controller.request(CXTransaction(action: action))
        let update = CXCallUpdate()
        update.localizedCallerName = mac
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        provider.reportCall(with: id, updated: update)
      } catch {
        try plain()
      }
    #endif
  }
  private func plain() throws {
    isPlain = true
    try CallAudio.prepare()
    try AVAudioSession.sharedInstance().setActive(true)
    onAudio(true)
  }
  func connected() {
    if let call, !isPlain { provider.reportOutgoingCall(with: call, connectedAt: nil) }
  }
  func mute(_ on: Bool) {
    guard let call, !isPlain else { return onMute(on) }
    controller.request(CXTransaction(action: CXSetMutedCallAction(call: call, muted: on))) { [weak self] error in
      if error != nil { Task { @MainActor in self?.onMute(on) } }
    }
  }
  /// The person hangs up.
  func end() {
    guard let call else { return }
    guard !isPlain else { return finish() }
    controller.request(CXTransaction(action: CXEndCallAction(call: call))) { [weak self] error in
      if error != nil { Task { @MainActor in self?.dropped(.failed) } }
    }
  }
  /// The Mac hung up, or can't be reached.
  func dropped(_ reason: CXCallEndedReason) {
    guard let call else { return }
    if !isPlain { provider.reportCall(with: call, endedAt: nil, reason: reason) }
    finish()
  }
  private func finish() {
    guard call != nil else { return }
    call = nil
    onAudio(false)
    if isPlain { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    onEnd()
  }
}

extension Phone: @preconcurrency CXProviderDelegate {
  func providerDidReset(_ provider: CXProvider) { finish() }
  func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
    do {
      try CallAudio.prepare()
      provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: nil)
      action.fulfill()
    } catch {
      action.fail()
      finish()
    }
  }
  func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    onMute(action.isMuted)
    action.fulfill()
  }
  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    finish()
    action.fulfill()
  }
  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) { onAudio(true) }
  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) { onAudio(false) }
}
