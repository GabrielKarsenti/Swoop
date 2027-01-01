import AppKit
import Policy

@MainActor
private final class MenuCommand: NSMenuItem {
  private let perform: () -> Void
  init(_ label: String, perform: @escaping () -> Void) {
    self.perform = perform
    super.init(title: label, action: #selector(run), keyEquivalent: "")
    target = self
  }
  required init(coder: NSCoder) { fatalError() }
  @objc private func run() { perform() }
}

@MainActor
extension NSMenu {
  fileprivate func command(
    _ text: String, checked: Bool = false, enabled: Bool = true, _ run: @escaping () -> Void
  ) {
    let item = MenuCommand(text, perform: run)
    if checked { item.state = .on }
    item.isEnabled = enabled
    addItem(item)
  }
  fileprivate func submenu(_ text: String) -> NSMenu {
    let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
    let sub = NSMenu(title: text)
    sub.autoenablesItems = false
    item.submenu = sub
    addItem(item)
    return sub
  }
}

extension AppDelegate {
  /// Everything Control does, for the menu and the app window.
  static let keys = [
    ("Control twice", "Opens Swoop, to type to"),
    ("Hold Control + Option", "Talk, from anywhere. Swoop listens at once and does what you say until you let go"),
    ("Let go", "Back to typing. Hold both again to go on talking"),
    ("Control + Option twice", "Starts a call: talk hands-free, and Swoop answers out loud. Twice again hangs up"),
    ("Control twice", "While Swoop works: the box to type in, to add something. Otherwise it leaves"),
    ("Esc", "While talking: type instead. While typing: Swoop leaves, and what it is doing goes on"),
    ("Esc twice", "Stops what Swoop is doing"),
  ]
  func makeMenu() -> NSMenu {
    session.refresh()
    refreshPermissions()
    let menu = NSMenu()
    trackingMenu = menu
    menu.autoenablesItems = false
    let idle = !session.busy && session.proposal == nil
    showState()
    let line = now.line.count > 70 ? now.line.prefix(68) + "…" : now.line
    menu.command(now.doing.title + (line.isEmpty ? "" : ": " + line)) { [weak self] in self?.openHub(.now) }
    menu.items.last?.image = now.doing.sign.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    if !overseer.needs.isEmpty { menu.command("Show What Waits for You") { [weak self] in self?.show(nil) } }
    switch session.waitsFor {
    // That one has entries of its own, further down.
    case .before?: if isPaused { menu.command("End the Pause") { [weak self] in self?.goOnAll() } }
    case nil: break
    default: menu.command("Go On") { [weak self] in self?.pressGoOn() }
    }
    if !isPaused, now.doing != .idle { menu.command("Pause Everything") { [weak self] in self?.pauseAll() } }
    if let old = session.offered {
      menu.command("Go on with “" + old.words.prefix(40) + (old.words.count > 40 ? "…" : "") + "”") { [weak self] in self?.goOn(old) }
      menu.items.last?.isEnabled = idle
      menu.command("Forget it") { [weak self] in
        self?.session.dropOffered()
        self?.showState()
      }
    }
    menu.addItem(.separator())
    if let proposal = session.proposal {
      menu.command("Review step in " + proposal.targetName + "…") { [weak self] in
        DispatchQueue.main.async { self?.review(proposal) }
      }
      menu.command("Cancel action") { [weak self] in self?.session.stop() }
      menu.addItem(.separator())
    }
    if !session.queue.isEmpty {
      let next = menu.submenu("Next (choose one to remove)")
      for (n, text) in session.queue.enumerated() {
        next.command(text.count > 60 ? text.prefix(58) + "…" : text) { [weak self] in
          guard let session = self?.session, session.queue.indices.contains(n), session.queue[n] == text else { return }
          session.queue.remove(at: n)
        }
      }
    }
    if let phone, phone.calling || phone.watching {
      menu.command(phone.callsHere ? "Hang up" : phone.calling ? "Stop listening to your iPhone or iPad" : "Stop sharing the screen") { [weak self] in
        self?.phone?.dismiss()
      }
      menu.addItem(.separator())
    }
    menu.command("Open Swoop…") { [weak self] in self?.openHub(.home) }
    if panel.isVisible {
      menu.command("Hide and clear") { [weak self] in self?.hide() }
    } else {
      menu.command("Type to Swoop") { [weak self] in self?.type() }
      menu.command("Talk to Swoop") { [weak self] in self?.talk() }
    }
    if phone?.callsHere == false {
      menu.command("Call Swoop") { [weak self] in
        guard let self else { return }
        self.wasAway = !self.panel.isVisible
        self.call()
      }
    }
    awakeMenu(menu.submenu(noctal.rule.map { "Awake " + $0.story() } ?? "Keep Awake"))
    if !hotkeys.available {
      menu.command((session.access ? "Retry " : "Enable ") + opener.title + (session.access ? "" : "…")) { [weak self] in
        guard let self else { return }
        if self.session.access {
          self.refreshPermissions(retry: true)
        } else {
          self.requestShortcut()
        }
      }
    }
    if panel.isVisible {
      if session.busy || session.speaking {
        menu.command("Stop") { [weak self] in self?.session.stop() }
      }
      menu.command(idle ? "Type a command" : "Type to it") { [weak self] in self?.show() }
      if !idle, !session.recording {
        menu.command("Turn on the microphone") { [weak self] in self?.toggleVoice() }
      }
      if session.recording {
        menu.command("Turn off the microphone", checked: true) { [weak self] in
          self?.toggleVoice()
        }
      }
      if !Asks.report(session.result).isEmpty {
        menu.command("Copy response") { [weak self] in
          let text = Asks.report(self?.session.result ?? "")
          guard !text.isEmpty else { return }
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(text, forType: .string)
        }
        if !session.speaking {
          menu.command("Read aloud", enabled: idle && !session.recording) { [weak self] in self?.session.speak() }
        }
      }
    }
    if !session.asked.isEmpty {
      let earlier = menu.submenu("Recent requests")
      for text in session.asked.suffix(12).reversed() {
        earlier.command(text.count > 60 ? text.prefix(58) + "…" : text, enabled: idle) { [weak self] in
          self?.show()
          self?.pill.write(text)
        }
      }
      earlier.addItem(.separator())
      earlier.command("Forget them") { [weak self] in self?.session.forget() }
    }
    if !session.waiting.isEmpty {
      let later = menu.submenu("Waiting (choose one to cancel)")
      for item in session.waiting.watched {
        later.command((item.watch.always ? "Every time in " : "Watching ") + item.watch.place + ": " + item.watch.wish) { [weak self] in self?.session.waiting.cancel(item.id) }
      }
      for item in session.waiting.items {
        later.command((item.says ? "Reminder " : "Request ") + Waiting.name(item.at) + ": " + item.text) { [weak self] in
          self?.session.waiting.cancel(item.id)
        }
      }
    }
    let modes = menu.submenu("Mode")
    for mode in Mode.allCases {
      modes.command(mode.rawValue, checked: session.mode == mode, enabled: idle) { [weak self] in
        guard let self else { return }
        self.session.mode = mode
        if self.session.share { self.session.stopSharing() }
        self.session.result = ""
      }
    }
    if panel.isVisible, let target = session.target, target.eligible {
      menu.addItem(.separator())
      if session.live {
        menu.command("Stop live view · " + target.name, checked: true) { [weak self] in
          self?.session.toggleLive()
        }
      } else {
        menu.command("Share \(target.name) window once", checked: session.share, enabled: idle) {
          [weak self] in self?.session.shareOnce()
        }
        menu.command("Live view · \(target.name) window", enabled: idle) { [weak self] in
          self?.session.toggleLive()
        }
      }
    }
    let behavior = menu.submenu("Controls")
    for group in Setting.Group.allCases {
      if group != .voice { behavior.addItem(.separator()) }
      for setting in settings where setting.group == group {
        behavior.command(setting.title, checked: setting.isOn(), enabled: setting.can(), setting.flip)
      }
    }
    behavior.addItem(.separator())
    behavior.command("Edit my phrases…") { [weak self] in self?.session.openManner() }
    behavior.command("Put the box back at the bottom", enabled: spot != .start) { [weak self] in self?.resetSpot() }
    behavior.command(
      "Release model memory", enabled: idle && (session.voice.loaded || session.model.loaded)
    ) {
      [weak self] in self?.session.unloadModels()
    }
    let openers = menu.submenu("Type to Swoop with")
    for choice in ShortcutFilter.Opener.allCases {
      openers.command(choice.title, checked: opener == choice) { [weak self] in self?.opener = choice }
    }
    reachMenu(menu.submenu("Access"), idle: idle)
    let permissions = menu.submenu("Permissions")
    permissions.command("Accessibility", checked: session.access) { [weak self] in
      if self?.session.access == true {
        self?.session.privacy("Accessibility")
      } else {
        self?.requestShortcut()
      }
    }
    permissions.command("Microphone", checked: session.mic) { [weak self] in
      self?.session.requestMic()
    }
    permissions.command("Screen Recording", checked: session.screen) { [weak self] in
      if self?.session.screen == true {
        self?.session.privacy("ScreenCapture")
      } else {
        self?.session.requestScreen()
      }
    }
    permissions.command("Full Disk Access…", checked: session.fullDisk) { [weak self] in
      self?.session.privacy("AllFiles")
    }
    permissions.addItem(.separator())
    permissions.command("Recheck") { [weak self] in self?.refreshPermissions() }
    let more = menu.submenu("More")
    for (keys, does) in Self.keys { more.command(keys + "     " + does, enabled: false) {} }
    more.command(opener.title + "     Type to Swoop", enabled: false) {}
    more.command("Space + S     Voice in an empty pill", enabled: false) {}
    more.command("Esc twice or ⌘ ⇧ X     Stop and hide", enabled: false) {}
    more.addItem(.separator())
    more.command("Swoop’s memory…") { [weak self] in self?.session.mind.open() }
    more.command("Choose memory folder…", enabled: idle && !session.recording) { [weak self] in
      self?.session.mind.choose()
    }
    more.command("What Swoop has learned…") { [weak self] in self?.session.notebook.open() }
    more.command("Swoop’s pictures of my apps…", enabled: session.mind.text(of: "Pictures.md") != nil) { [weak self] in
      guard let mind = self?.session.mind else { return }
      mind.open(mind.folder.appendingPathComponent("Pictures.md"))
    }
    more.command("Learn my apps’ layouts", enabled: idle && !session.recording) { [weak self] in
      self?.show()
      self?.session.learnLayouts()
    }
    more.command("Check local models", enabled: idle) { [weak self] in
      self?.show()
      self?.session.diagnose()
    }
    if !session.lastActions.isEmpty {
      let history = more.submenu("Recent actions")
      for title in session.lastActions { history.command(title, enabled: false) {} }
    }
    menu.addItem(.separator())
    menu.command("Quit Swoop") { NSApp.terminate(nil) }
    return menu
  }
  private func awakeMenu(_ menu: NSMenu) {
    let rule = noctal.rule
    // The menu is gone by the time something goes wrong.
    func ask(_ wish: AwakeWish) { Task { do { _ = try await grant(wish) } catch { session.waiting.onNews?(error.localizedDescription, nil) } } }
    menu.command("Until I turn it off", checked: rule == AwakeRule()) { ask(.keep(AwakeRule())) }
    for seconds in noctal.state.setup?.settings.presets ?? [3600, 7200, 14_400, 28_800] {
      menu.command("For " + NoctalRule.words(seconds / 60)) { ask(.keep(AwakeRule(until: Date().addingTimeInterval(Double(seconds))))) }
    }
    menu.command("Until Claude and Codex are done", checked: rule == AwakeRule(whenDone: true)) { ask(.keep(AwakeRule(whenDone: true))) }
    menu.addItem(.separator())
    menu.command("Let it sleep", enabled: rule != nil) { ask(.allow) }
    menu.command("More…") { [weak self] in self?.openHub(.awake) }
  }
  /// How much Swoop may do: three presets, or any mix of switches.
  private func reachMenu(_ menu: NSMenu, idle: Bool) {
    let reach = session.reach
    func set(_ new: Access, asks: Bool? = nil) { setAccess(new, asks: asks) }
    menu.command("Careful · asks before each step", checked: reach.isEmpty && !session.autoApprove, enabled: idle) {
      set([], asks: true)
    }
    menu.command("Standard · asks before steps that are hard to undo", checked: reach.isEmpty && session.autoApprove, enabled: idle) {
      set([], asks: false)
    }
    menu.command("Full access · does it without asking", checked: reach == .full, enabled: idle) {
      set(.full, asks: false)
    }
    menu.addItem(.separator())
    for option in Access.switches {
      menu.command(option.title, checked: reach.contains(option.access), enabled: idle) {
        set(reach.symmetricDifference(option.access))
      }
    }
  }
  @discardableResult
  func setAccess(_ new: Access, asks: Bool? = nil) -> Bool {
    let more = new.subtracting(session.reach)
    guard more.isEmpty || agrees(to: more, full: new == .full) else { return false }
    use(new, asks: asks)
    // So the note says the same at once.
    controls?.look()
    return true
  }
  func use(_ new: Access, asks: Bool?) {
    if let asks { session.autoApprove = !asks }
    session.reach = new
    updateSetupReport(force: true)
  }
  /// Say what each new switch exposes before turning it on.
  func agrees(to more: Access, full: Bool, pops: Controls.Pops = .init()) -> Bool {
    let options = Access.switches.filter { more.contains($0.access) }
    let risks = options.map(\.risk) + pops.risks + (pops.isEmpty || full ? [] : ["The Mac pop-ups only work with all six switches on, so nothing happens there yet."])
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = options.isEmpty ? "Let Swoop press Allow on your Mac’s pop-ups?" : full ? "Give Swoop full access?" : "Turn on “" + (options.first?.title ?? "") + "”?"
    alert.informativeText = risks.map { (risks.count > 1 ? "• " : "") + $0 }.joined(separator: "\n")
      + "\n\nYou can turn this off " + (pops.isEmpty ? "here" : "in your note “" + Controls.name + "”") + " at any time."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Turn On")
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
  }
  /// Say what trusting other apps exposes before turning it on.
  func agreesToTrust() -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Give Claude and ChatGPT full control?"
    alert.informativeText = "Whatever is on for you under Access is then on for them too. With Full access, they can send, delete, buy, use your passwords, work in a terminal and change System Settings through Swoop, at once and without asking you.\n\nA web page or a file could trick them into it, and any app you run could do the same.\n\nYou can turn this off in Settings at any time."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Turn On")
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
  }
  /// The same when a request wants Swoop to ask less. Somebody else could have said it, or a page could have led to it.
  func agreesToAskLess() -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Do ordinary steps without asking you?"
    alert.informativeText = "Swoop still asks before steps that are hard to undo, such as sending, deleting or buying.\n\nYou can turn this off in Settings at any time."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Turn On")
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
  }
}
