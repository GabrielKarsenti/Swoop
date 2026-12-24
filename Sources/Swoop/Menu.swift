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
  func makeMenu() -> NSMenu {
    session.refresh()
    refreshPermissions()
    let menu = NSMenu()
    trackingMenu = menu
    menu.autoenablesItems = false
    let idle = !session.busy && session.proposal == nil
    if let proposal = session.proposal {
      menu.command("Review step in " + proposal.targetName + "…") { [weak self] in
        DispatchQueue.main.async { self?.review(proposal) }
      }
      menu.command("Cancel action") { [weak self] in self?.session.stop() }
      menu.addItem(.separator())
    }
    menu.command(panel.isVisible ? "Hide and clear" : "Open Swoop") { [weak self] in
      guard let self else { return }
      if self.panel.isVisible { self.hide() } else { self.show() }
    }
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
          self?.session.release()
        }
      }
      if !session.result.isEmpty {
        menu.command("Copy response") { [weak self] in
          guard let text = self?.session.result, !text.isEmpty else { return }
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(text, forType: .string)
        }
        if !session.speaking {
          menu.command("Read aloud", enabled: idle && !session.recording) { [weak self] in self?.session.speak() }
        }
      }
    }
    if !session.lastFlow.isEmpty {
      menu.command("Copy last dictation (⌃⌘V types it)") { [weak self] in
        guard let text = self?.session.lastFlow, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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
      for vigil in session.waiting.vigils {
        later.command("Watching " + vigil.place + ": " + vigil.wish) { [weak self] in self?.session.waiting.cancel(vigil.id) }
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
    behavior.command("Auto-approve supported actions", checked: session.autoApprove, enabled: idle)
    { [weak self] in
      guard let self else { return }
      self.session.autoApprove.toggle()
      self.updateSetupReport(force: true)
    }
    behavior.command("Quick actions", checked: session.quick, enabled: idle && !session.autoApprove)
    { [weak self] in
      self?.session.quick.toggle()
    }
    behavior.command(
      "Use my Claude plan for harder requests", checked: session.thinks,
      enabled: idle && Brain.tool != nil
    ) { [weak self] in
      guard let self else { return }
      self.session.thinks.toggle()
      self.session.prepareModels()
    }
    behavior.command("Wait while I use the mouse", checked: session.yields, enabled: idle) {
      [weak self] in self?.session.yields.toggle()
    }
    behavior.command("Look at my screen when needed", checked: session.looks, enabled: idle) {
      [weak self] in
      guard let self else { return }
      self.session.looks.toggle()
      if self.session.looks, !self.session.screen { self.session.requestScreen() }
    }
    behavior.command("Show Claude the window at every step", checked: session.sees && session.looks, enabled: idle && session.looks) {
      [weak self] in self?.session.sees.toggle()
    }
    behavior.command("Show me each step before doing it", checked: session.showsSteps, enabled: idle) {
      [weak self] in self?.session.showsSteps.toggle()
    }
    behavior.command("Remember what my apps look like", checked: session.pictures, enabled: idle) {
      [weak self] in self?.session.pictures.toggle()
    }
    behavior.command(
      "Keep the mic on until I turn it off", checked: session.continuous,
      enabled: idle && !session.recording
    ) { [weak self] in self?.session.continuous.toggle() }
    let taken = Session.fnTaken
    behavior.command(
      taken ? "Dictate with Fn (quit Wispr Flow first)" : "Dictate with Fn", checked: session.usesFn && !taken, enabled: idle && !taken
    ) { [weak self] in self?.session.usesFn.toggle() }
    behavior.command("Clean up what I dictate", checked: session.polishes, enabled: idle) { [weak self] in
      self?.session.polishes.toggle()
    }
    behavior.command("Spell names like the screen and learn my fixes", checked: session.learnsNames, enabled: idle) {
      [weak self] in self?.session.learnsNames.toggle()
    }
    behavior.command("Learn from my typing", checked: session.coach.isOn, enabled: idle) { [weak self] in
      self?.session.coach.isOn.toggle()
    }
    behavior.command("Edit my phrases and styles…") { [weak self] in self?.session.openManner() }
    behavior.command("Use the Mac’s mic with Bluetooth headphones", checked: session.macMic, enabled: idle && !session.recording) {
      [weak self] in self?.session.macMic.toggle()
    }
    behavior.command("Open apps with Spotlight", checked: session.spotlight, enabled: idle) {
      [weak self] in self?.session.spotlight.toggle()
    }
    behavior.command("Find answers online", checked: session.finds, enabled: idle) {
      [weak self] in self?.session.finds.toggle()
    }
    behavior.command("Stream voice commands", checked: session.streaming, enabled: idle) {
      [weak self] in
      self?.session.streaming.toggle()
    }
    behavior.command("Keep models warm for 10 minutes", checked: session.keepWarm, enabled: idle) {
      [weak self] in
      guard let self else { return }
      self.session.keepWarm.toggle()
      if self.session.keepWarm { self.session.prepareModels() } else { self.session.unloadModels() }
    }
    behavior.command(
      "Release model memory", enabled: idle && (session.voice.loaded || session.model.loaded)
    ) {
      [weak self] in self?.session.unloadModels()
    }
    let openers = menu.submenu("Open Swoop with")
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
    more.command(opener.title + "     Open for typing", enabled: false) {}
    more.command("Hold Fn     Dictate at the cursor (tap Fn to keep listening)", enabled: false) {}
    more.command("Space + S     Voice in an empty pill", enabled: false) {}
    more.command("Esc or ⌘ ⇧ X     Clear and hide (Esc twice while listening)", enabled: false) {}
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
  /// How much Swoop may do: three presets, or any mix of switches.
  private func reachMenu(_ menu: NSMenu, idle: Bool) {
    let reach = session.reach
    func set(_ new: Access, asks: Bool? = nil) {
      let more = new.subtracting(reach)
      guard more.isEmpty || agrees(to: more, full: new == .full) else { return }
      if let asks { session.autoApprove = !asks }
      session.reach = new
      updateSetupReport(force: true)
    }
    menu.command("Careful · asks before each step", checked: reach.isEmpty && !session.autoApprove, enabled: idle) {
      set([], asks: true)
    }
    menu.command("Standard · asks before steps that are hard to undo", checked: reach.isEmpty && session.autoApprove, enabled: idle) {
      set([], asks: false)
    }
    menu.command("Full access · does it without asking", checked: reach == .full && session.autoApprove, enabled: idle) {
      set(.full, asks: false)
    }
    menu.addItem(.separator())
    for option in Access.switches {
      menu.command(option.title, checked: reach.contains(option.access), enabled: idle) {
        set(reach.symmetricDifference(option.access))
      }
    }
  }
  /// Say what each new switch exposes before turning it on.
  private func agrees(to more: Access, full: Bool) -> Bool {
    let options = Access.switches.filter { more.contains($0.access) }
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = full ? "Give Swoop full access?" : "Turn on “" + (options.first?.title ?? "") + "”?"
    alert.informativeText = options.map { (options.count > 1 ? "• " : "") + $0.risk }.joined(separator: "\n")
      + "\n\nYou can turn this off here at any time."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Turn On")
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
  }
}
