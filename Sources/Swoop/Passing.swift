import AppKit
import Policy

@MainActor
extension Session {
  /// What the box says, when it is only a report. A question, a problem, an alarm and anything
  /// that waits for the person stay up. Empty when all of it is settled by now.
  var passing: String? {
    guard !busy, proposal == nil, typist == nil, !openBox, !speaking, pursuit == nil, unread.isEmpty, !failed else { return nil }
    let text = word ?? result, report = Asks.report(text)
    // The question next to it stays.
    guard !report.isEmpty else { return text.isEmpty || openAsk != nil ? nil : "" }
    return word != nil || Notice.passes(report, written: answered, asked: question) ? report : nil
  }
  /// The status says how it ended, such as “Stopped”. The bar shows that when there is nothing else to read.
  var word: String? {
    guard !busy, proposal == nil, current(result).isEmpty, status.contains(Self.notYou) || ["No speech", "Stopped", "Cancelled", "Not sent", "Microphone off"].contains(where: status.hasPrefix) else { return nil }
    return recording ? status : status.replacingOccurrences(of: " Still listening.", with: "")
  }
  /// What the bar or the box below it has to show.
  var message: String { shows(failed ? status : word ?? result) }
  static let notYou = "didn’t sound like you"
  /// Takes the text away. The conversation goes on.
  func dismiss() {
    result = ""
    answered = false
    failed = false
    lasting = false
    sawNews()
    status = "Ready on this Mac"
  }
  /// The box went away by itself. For a while “now make it shorter” still makes sense.
  func rest() {
    dismiss()
    prompt = ""
    isOpen = false
    rested = ProcessInfo.processInfo.systemUptime
    expireCache()
  }
  /// The box comes back. After ten minutes it is a new conversation.
  func wake() {
    if let rested, ProcessInfo.processInfo.systemUptime - rested > 600, !busy, proposal == nil, !recording { clear() }
    rested = nil
  }
}

@MainActor
extension AppDelegate {
  /// A plain report such as “Opened Messages” goes away after a few seconds.
  func watchNotice() {
    if session.busy || session.recording { lingering = false }
    let now = panel.isVisible && !hosting && phone?.calling != true ? session.passing : nil
    guard now != passing else { return }
    passing = now
    farewell?.invalidate()
    farewell = nil
    if now != nil { wait(noticeTime) }
  }
  private func wait(_ seconds: Double) {
    let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.letGo() }
    }
    RunLoop.main.add(timer, forMode: .common)
    farewell = timer
  }
  private func letGo() {
    farewell = nil
    guard passing != nil, passing == session.passing else { return }
    // The mouse is on it, so somebody is reading it or about to press something.
    let mouse = NSEvent.mouseLocation
    guard !dragging, !panel.frame.contains(mouse) || checking, !answerBox.contains(mouse) || checking else { return wait(1) }
    passing = nil
    if inUse {
      pill.dismiss()
      lingering = !session.recording
    } else if session.openAsk != nil {
      pill.dismiss()
    } else {
      putAway()
    }
  }
  /// The person is typing in the box, has something in it, or is talking to it.
  private var inUse: Bool {
    session.recording || !pill.typed.isEmpty || !session.pasted.isEmpty
      || pill.hasTypingFocus && (panel.isKeyWindow || answerBox.panel.isKeyWindow)
  }
  /// The close button of an answer. Only the answer goes, and the box has a button of its own.
  /// On a step that waits for a yes it means no.
  func closeAnswer() {
    if session.proposal != nil { return session.stop() }
    // Closed twice, the question goes from the bar as well. It still waits, and the window shows it.
    if !session.failed, session.word == nil, session.current(session.result).isEmpty { session.questions.moveOn() }
    pill.dismiss()
    if !session.recording, answerBox.panel.isKeyWindow { panel.makeKey() }
  }
  /// The box goes, and what was said is still remembered.
  func putAway() {
    lingering = false
    stopFollowing()
    unsent = ""
    pill.endEditing(keeping: false)
    session.rest()
    pill.sync()
    answerBox.close()
    panel.orderOut(nil)
  }
  /// The report is gone and the box only stayed to be typed in. Somewhere else was clicked instead.
  func leaveIfIdle() {
    guard lingering else { return }
    DispatchQueue.main.async { [self] in
      guard lingering, !inUse, !session.busy, session.proposal == nil, session.message.isEmpty else { return }
      putAway()
    }
  }
}

@MainActor
extension AppDelegate {
  /// Swoop flips one of its own switches, because the person asked for it. It happens once the
  /// request is over, since a switch can matter to what is still running.
  func change(_ wanted: OwnSetting, to on: Bool) -> String {
    guard let setting = settings.first(where: { $0.id == wanted.rawValue }) else { return "I don’t have that setting." }
    let title = "“" + setting.title + "”"
    let state = on ? "on" : "off"
    guard setting.isOn() != on else { return title + " is already " + state + "." }
    asking = true
    let can = setting.can()
    asking = false
    guard can else { return "I can’t change " + title + " right now." }
    guard wanted != .approve || !on || NSApp.modalWindow == nil else { return Self.isAsking }
    let later = session.recording && !setting.can(), asksLess = wanted == .approve && on
    Task { [weak self] in
      for _ in 0..<6000 {
        guard let setting = self?.settings.first(where: { $0.id == wanted.rawValue }), setting.isOn() != on else { break }
        if setting.can() {
          if asksLess {
            self?.outside { app in
              if !setting.isOn(), app.agreesToAskLess(), !setting.isOn() { setting.flip() }
              app.pill.sync()
              app.hub?.model.refresh()
            }
          } else {
            setting.flip()
          }
          break
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
      self?.pill.sync()
      self?.hub?.model.refresh()
    }
    if asksLess { return Self.confirm }
    return "Turned " + state + " " + title + (later && ["mic", "macMic", "mine"].contains(setting.id) ? " for when the mic goes off." : ".")
  }
  private static let confirm = "Confirm it in the window that comes up on your Mac."
  private static let isAsking = "Answer the window that is open on your Mac first."
  /// A window that waits for an answer holds up the task that opens it, and with that everything else, also the
  /// phone. From here only the window waits.
  private func outside(_ work: @escaping @MainActor (AppDelegate) -> Void) {
    RunLoop.main.perform(inModes: [.common]) { [weak self] in
      MainActor.assumeIsolated { if let self { work(self) } }
    }
  }
  /// Less access at once. For more, or for less asking, the person confirms it in a window that says what it means.
  func change(_ reach: OwnReach) -> String {
    let level: Reach = reach == .careful ? .careful : reach == .standard ? .standard : .full
    guard reachLevel != level else { return "I’m already set to " + level.title.lowercased() + "." }
    let asksLess = level == .standard && !session.autoApprove
    guard level != .full && !asksLess || NSApp.modalWindow == nil else { return Self.isAsking }
    Task { [weak self] in
      while self?.session.busy == true { try? await Task.sleep(for: .milliseconds(100)) }
      self?.outside { app in
        if !asksLess || app.agreesToAskLess() { app.setReach(level) }
        app.hub?.model.refresh()
      }
    }
    return level == .full || asksLess ? Self.confirm : "Set to " + level.title.lowercased() + "."
  }
}
