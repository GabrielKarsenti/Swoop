import AppKit
import Combine
import CoreImage.CIFilterBuiltins
import Observation
import Policy

/// A switch as the window shows it.
@MainActor
@Observable
final class HubSwitch: Identifiable {
  @ObservationIgnored let setting: Setting
  nonisolated let id: String
  var can: Bool
  var isOn: Bool {
    didSet {
      guard isOn != setting.isOn() else { return }
      setting.flip()
      // It may have said no, or changed what others can do.
      onChange()
    }
  }
  @ObservationIgnored var onChange: () -> Void = {}
  init(_ setting: Setting) {
    self.setting = setting
    id = setting.id
    can = setting.can()
    isOn = setting.isOn()
  }
  func refresh() {
    can = setting.can()
    let now = setting.isOn()
    if isOn != now { isOn = now }
  }
}

struct HubWord: Equatable, Identifiable {
  let name: String
  let also: [String]
  var id: String { name }
}
struct HubDay: Equatable, Identifiable {
  let day: Date
  let entries: [Journal.Entry]
  var id: Date { day }
}
struct HubPermission: Equatable, Identifiable {
  let id: String
  let title: String
  let why: String
  let isOn: Bool
}

/// The paired iPhone and iPad, as the window shows them.
struct HubPhone: Equatable {
  struct Paired: Equatable, Identifiable {
    let id: String
    let name: String
    let isConnected: Bool
  }
  var devices = [Paired]()
  var problem = ""
}
/// A code to pair with. The picture is made once.
struct HubCode: Identifiable {
  let link: URL
  let picture: NSImage
  var id: URL { link }
}

/// What Swoop's window shows. The app itself stays in `AppDelegate` and `Session`.
@MainActor
@Observable
final class HubModel {
  enum Filter: String, CaseIterable, Identifiable {
    case all = "All"
    case dictations = "Typed"
    case requests = "Requests"
    var id: String { rawValue }
    var kind: Journal.Kind? { self == .all ? nil : self == .dictations ? .dictation : .request }
  }
  @ObservationIgnored private weak var app: AppDelegate?
  /// Whether anyone can see the window. Hidden, it doesn't keep up.
  @ObservationIgnored var isShown: () -> Bool = { false }
  @ObservationIgnored private var following: AnyCancellable?
  let records: Records
  let noctal: Noctal
  let plans: Plans
  let chats: ChatBook
  let inbox: Inbox
  let computers: Computers
  let now: Now
  let overseer: Overseer
  /// “Answer macOS’s own pop-ups” is on.
  private(set) var mayAnswerMac = false
  /// The same question as in the menu, with what it exposes.
  func allowMac() {
    guard let app else { return }
    app.setAccess(app.session.reach.union(.prompts))
    refresh()
  }
  var page: Hub? = .home { didSet { if page != oldValue { refresh() } } }
  var search = "" { didSet { if search != oldValue { find() } } }
  var filter = Filter.all { didSet { if filter != oldValue { find() } } }
  private(set) var days = [HubDay]()
  private(set) var words = [HubWord]()
  private(set) var recent = [Journal.Entry]()
  private(set) var groups = [(group: Setting.Group, switches: [HubSwitch])]()
  private(set) var permissions = [HubPermission]()
  private(set) var movedBox = false
  /// How far Swoop is with the person's voice. Empty when it doesn't tell voices apart.
  private(set) var ownVoice = ""
  private(set) var knowsVoice = false
  private(set) var problem = ""
  private(set) var phone = HubPhone()
  /// The names and places of the saved passwords. The window never gets a password back.
  private(set) var passwords = [SavedPassword]()
  /// “Type in password boxes” is on, under Access.
  private(set) var mayTypePasswords = false
  private(set) var passwordProblem = ""
  @ObservationIgnored private var hasSamples = false
  var entry: PasswordEntry?
  /// On screen while a phone may pair. Closing it ends that.
  var code: HubCode? { didSet { if oldValue != nil, code == nil { app?.phone?.cancelCode() } } }
  var reach = Reach.standard {
    didSet {
      guard let app, reach != app.reachLevel else { return }
      app.setReach(reach)
      refresh()
    }
  }
  var loudness = Loudness.usual {
    didSet { if let app, loudness != app.session.loudness { app.session.loudness = loudness } }
  }
  /// Once the slider is let go, how loud that is.
  func hearLoudness() { app?.session.chime() }
  func openControls() { app?.openControls() }
  var opener = ShortcutFilter.Opener.rightCommand {
    didSet { if let app, opener != app.opener { app.opener = opener } }
  }

  init(_ app: AppDelegate) {
    self.app = app
    records = app.session.records
    (noctal, plans, chats, inbox) = (app.noctal, app.plans, app.chats, app.inbox)
    (now, overseer, computers) = (app.now, app.overseer, app.computers)
    refresh()
    app.phone?.onChange = { [weak self] in self?.refresh() }
    // Switches wait while Swoop works, and a request shows up when it ends.
    following = app.session.objectWillChange.debounce(for: .milliseconds(150), scheduler: RunLoop.main).sink { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.isShown() else { return }
        self.refresh()
      }
    }
  }
  func refresh() {
    guard let app else { return }
    records.recount()
    find()
    app.session.mind.refresh()
    let vault = app.session.mind.vault
    // The note's opening lines are facts without a name.
    let known = (vault.note(named: "Words")?.facts ?? []).filter { !$0.name.isEmpty }.map { HubWord(name: $0.name, also: $0.also) }
    if words != known { words = known }
    if groups.isEmpty {
      let settings = app.settings
      groups = Setting.Group.allCases.map { group in
        (group, settings.filter { $0.group == group }.map { setting in
          let item = HubSwitch(setting)
          item.onChange = { [weak self] in self?.refresh() }
          return item
        })
      }
    } else {
      groups.forEach { $0.switches.forEach { $0.refresh() } }
    }
    if mayAnswerMac != Access.allows(.prompts) { mayAnswerMac = Access.allows(.prompts) }
    if page == .settings, !hasSamples {
      let saved = PasswordStore.own.list()
      if passwords != saved { passwords = saved }
      if mayTypePasswords != Access.allows(.passwordBoxes) { mayTypePasswords = Access.allows(.passwordBoxes) }
    }
    if reach != app.reachLevel { reach = app.reachLevel }
    if opener != app.opener { opener = app.opener }
    if loudness != app.session.loudness { loudness = app.session.loudness }
    movedBox = app.spot != .start
    let sound = app.session.known
    knowsVoice = sound.voice.learned > 0
    ownVoice = sound.isOn || knowsVoice ? sound.story : ""
    let paired = HubPhone(
      devices: app.phone.map { phone in phone.devices.map { .init(id: $0.id, name: $0.device.name, isConnected: phone.isConnected($0.id)) } } ?? [],
      problem: app.phone?.problem ?? "")
    if phone != paired { phone = paired }
    if app.phone?.offer == nil, code != nil { code = nil }
    let session = app.session
    let now = [
      HubPermission(id: "access", title: "Accessibility", why: "To notice Control, and to type and click for you", isOn: session.access),
      HubPermission(id: "mic", title: "Microphone", why: "To hear you, while you hold the key or turn it on", isOn: session.mic),
      HubPermission(id: "screen", title: "Screen Recording", why: "To see the window in front when a request needs it", isOn: session.screen),
    ]
    if permissions != now { permissions = now }
  }
  private func find() {
    let entries = records.journal.found(search, kind: filter.kind)
    let calendar = Calendar.current
    var days = [HubDay]()
    var run = [Journal.Entry]()
    func close() {
      guard let first = run.first else { return }
      days.append(HubDay(day: calendar.startOfDay(for: first.at), entries: run))
      run = []
    }
    for entry in entries {
      if let last = run.last, !calendar.isDate(last.at, inSameDayAs: entry.at) { close() }
      run.append(entry)
    }
    close()
    if self.days != days { self.days = days }
    let newest = Array(records.journal.found("", kind: .request).lazy.filter { $0.text != nil }.prefix(4))
    if recent != newest { recent = newest }
  }

  /// For pictures of the window.
  func use(_ sample: [HubWord]) { words = sample }

  // MARK: What the buttons do

  func show(_ need: Now.Row) { app?.show(need.detail) }
  func pauseAll() { app?.pauseAll() }
  func goOn() { app?.pressGoOn() }
  func stopRequest() { app?.session.stop() }
  func hold(_ on: Bool) {
    app?.session.isHeld = on
    if on { app?.session.ask(.hold, isQuestion: false) }
    app?.showState()
  }
  func addNext(_ text: String) -> Bool {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let app, !text.isEmpty, text.count <= 1000, app.session.queue.count < 20 else { return false }
    app.session.queue.append(text)
    app.showState()
    return true
  }
  func removeNext(_ number: Int, _ text: String) {
    guard let app, app.session.queue.indices.contains(number), app.session.queue[number] == text else { return }
    app.session.queue.remove(at: number)
    app.showState()
  }
  func cancelWaiting(_ id: UUID) { app?.session.waiting.cancel(id) }
  func goOn(_ old: Unfinished) { app?.goOn(old) }
  func forget() {
    app?.session.dropOffered()
    app?.showState()
  }
  func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
  func delete(_ entry: UUID) {
    records.delete(entry)
    find()
  }
  func clearHistory() {
    records.clear()
    find()
  }
  /// Returns whether the word was added, so the fields can be emptied.
  func add(_ word: String, heardAs: String) -> Bool {
    let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
    let wrong = heardAs.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !word.isEmpty else { return false }
    do {
      // Typed here, it is spelled exactly the way they want it.
      let parts = wrong.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      for part in parts.isEmpty ? [nil] : parts.map(Optional.some) { try app?.session.spell(Spelling(word, wrong: part), typed: true) }
      problem = ""
      refresh()
      return true
    } catch {
      problem = error.localizedDescription
      return false
    }
  }
  func remove(_ word: String) {
    guard let mind = app?.session.mind else { return }
    mind.refresh()
    if let note = mind.text(of: "Words.md"), let next = Vault.unlearn(word, in: note) { mind.write("Words.md", next) }
    refresh()
  }
  /// Gives what went wrong, or nil once it is in the Keychain.
  func save(_ saved: SavedPassword, _ password: String) -> String? {
    if hasSamples { return nil }
    if let same = passwords.first(where: { $0.id != saved.id && $0.place == saved.place && Rules.normal($0.name) == Rules.normal(saved.name) }) {
      return "You already saved “" + same.name + "” for " + same.place.title + ". Replace that one, or use another name."
    }
    do { try PasswordStore.own.save(saved, password) } catch { return error.localizedDescription }
    passwordProblem = ""
    refresh()
    return nil
  }
  func delete(_ saved: SavedPassword) {
    do {
      try PasswordStore.own.delete(saved.id)
      passwordProblem = ""
    } catch { passwordProblem = error.localizedDescription }
    refresh()
  }
  /// The same question as in the menu, with what it exposes.
  func allowPasswords() {
    guard let app else { return }
    app.setAccess(app.session.reach.union(.passwordBoxes))
    refresh()
  }
  /// For pictures of the window, which never show the real ones.
  func use(_ passwords: [SavedPassword], mayType: Bool) { (self.passwords, mayTypePasswords, hasSamples) = (passwords, mayType, true) }
  func pairPhone() {
    guard let link = app?.phone?.makeCode().link, let picture = Self.square(link.absoluteString) else { return }
    code = HubCode(link: link, picture: picture)
  }
  /// For pictures of the window.
  func use(_ phone: HubPhone) { self.phone = phone }
  func forgetPhone(_ id: String) {
    app?.phone?.forget(id)
    refresh()
  }
  /// A QR code, one pixel per dot.
  private static func square(_ text: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "L"
    guard let image = filter.outputImage else { return nil }
    let picture = NSImage(size: image.extent.size)
    picture.addRepresentation(NSCIImageRep(ciImage: image))
    return picture
  }
  func resetBox() {
    app?.resetSpot()
    refresh()
  }
  func forgetVoice() {
    app?.session.known.forget()
    refresh()
  }
  func editPhrases() { app?.session.openManner() }
  func openMemory() { app?.session.mind.open() }
  func openLessons() { app?.session.notebook.open() }
  func allow(_ permission: String) {
    guard let app else { return }
    switch permission {
    case "access": if app.session.access { app.session.privacy("Accessibility") } else { app.requestShortcut() }
    case "mic": app.session.requestMic()
    default: if app.session.screen { app.session.privacy("ScreenCapture") } else { app.session.requestScreen() }
    }
    refresh()
  }
}
