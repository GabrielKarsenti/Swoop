import Foundation
import Testing

@testable import Policy

private func ask(_ text: String, _ buttons: [String] = ["Don’t Allow", "Allow"]) -> Approval.Question { .init(text: [text], buttons: buttons) }
private func wide(_ text: String) -> Approval.Pop? { Approval.wide(ask(text)) }

@Test func controlsNoteGoesRoundAndKeepsWhatIsTheirs() throws {
  let off = Controls(access: [], pops: .init())
  let all = Controls(access: .full, pops: .init(Set(Approval.Kind.allCases), always: true))
  for one in [off, all, Controls(access: [.prompts, .secrets], pops: .init([.camera, .location]))] {
    #expect(Controls(one.note, now: off) == one && Controls(one.note, now: all) == one)
    // The same words with other ticks are the same note.
    #expect(one.mark(off.note) == one.note && off.mark(one.note) == off.note)
    #expect(Controls.Pops(words: one.pops.words) == one.pops)
  }
  let mine = off.note.replacingOccurrences(of: "- [ ] Use the camera", with: "My own words\r\n\t* [X]   use the camera  ") + "\n- [x] Press Allow in Claude\n- [x] Approve Claude’s questions\n- [-] Use the microphone"
  let read = try #require(Controls(mine, now: off))
  #expect(read == Controls(access: [], pops: .init([.camera])) && read.mark(mine).contains("My own words") && off.mark(mine).contains("* [ ]   use the camera  "))
  // Nothing in it says something about Claude, whatever is added.
  #expect(read.mark(mine).contains("- [x] Press Allow in Claude") && Controls("- [x] Press Allow in Claude", now: all) == nil)
  #expect(Controls("", now: all) == nil && Controls("# Claude Full Access Controls", now: all) == nil)
  // A switch that isn't there stays, and a pop-up that isn't there is off.
  #expect(Controls("- [ ] Open any file or program", now: all) == Controls(access: Access.full.subtracting(.anyFile), pops: .init()))
  // The same line twice, once without its tick.
  #expect(Controls("- [x] Open any file or program\n- [ ] Open any file or program", now: off)?.access == [] && Controls("- [ ] Open any file or program\n- [x] Open any file or program", now: off)?.access == [])
}
@Test func whatCountsAsMore() {
  let some = Controls.Pops([.files, .camera]), other = Controls.Pops([.camera, .screen], always: true)
  #expect(some.common(other) == .init([.camera]) && other.more(than: some) == .init([.screen], always: true) && some.more(than: some).isEmpty)
  #expect(other.risks.count == 2 && some.risks.count == 1 && Controls.Pops().risks.isEmpty && some.risks[0].contains("use the camera"))
}
@Test func wideMacPopUps() {
  let known: [(String, Approval.Kind)] = [
    ("Allow “Meadow” to access your camera?", .camera), ("“Meadow” would like to access the camera.", .camera), ("Allow “Meadow” to access your microphone?", .microphone),
    ("“Meadow” would like to record your system audio.", .screen), ("“Meadow” would like access to record your system audio.", .screen), ("“Meadow” would like to capture the contents of the system display.", .screen),
    ("“Meadow” would like to record this computer’s screen and audio.", .screen), ("Allow “Meadow” to access your contacts?", .contacts), ("Allow “Meadow” to access all information for your contacts?", .contacts),
    ("Allow “Meadow” to access your calendar?", .calendar), ("Allow “Meadow” full access to your calendar?", .calendar), ("Allow “Meadow” to add events to your calendar?", .calendar), ("Allow “Meadow” to access your reminders?", .calendar),
    ("Allow “Meadow” to access your photo library?", .photos), ("Allow “Meadow” full access to your photo library?", .photos), ("Allow “Meadow” to add photos and videos to your photo library?", .photos),
    ("Allow “Meadow” to use your location?", .location), ("“Meadow” would like to use your current location.", .location), ("“Meadow” would like to modify apps on your Mac.", .apps),
    ("Allow “Meadow” to use Bluetooth?", .other), ("Allow “Meadow” to access what is said using speech recognition?", .other), ("Allow “Meadow” to access your Home data?", .other),
    ("Allow “Meadow” to access your music, video activity, and media library in Apple Music?", .other), ("Allow “Meadow” to access your motion and fitness activity?", .other),
    ("Allow “Meadow” to access files on connected cameras and in storage?", .files), ("“Meadow” would like to access files in your Documents folder.", .files), ("“Meadow” wants to access files managed by “Harbor”.", .files),
    ("“Meadow” would like to access a file used in Software Development.", .files), ("“Meadow” would like to access data from other apps.\nKeeping app data separate makes it easier to manage.", .data),
    ("Allow “Meadow” to find devices on local networks?", .network), ("“Meadow” would like to send you notifications.", .notifications),
  ]
  for (text, kind) in known { #expect(wide(text)?.kind == kind && wide(text)?.app == "Meadow", "\(text)") }
  #expect(wide("“Meadow” wants access to control “Finder”. Allowing control will provide access to documents and data in “Finder”, and to perform actions within that app.") == .init(app: "Meadow", kind: .control, target: "Finder"))
  for never in [
    // Who asks runs commands, or is Claude or Swoop.
    "Allow “Claude” to access your camera?", "“Claude” would like to access files in your Documents folder.", "“Claude Code” would like to access data from other apps.", "“Terminal” would like to access the camera.",
    "“Meadow” wants access to control “Claude”.", "“Meadow” wants access to control “Swoop”.", "“Meadow” wants access to control “System Events”.", "“Meadow” wants access to control “Terminal”.", "Allow “Swoop” to access your microphone?",
    "Allow “Meadow” to access your “Claude” data?", "“Meadow” wants to access files managed by “Passwords”.",
    // The administrator, passwords, passkeys, other apps' keys and downloads.
    "“Meadow” would like to administer your computer.", "“Meadow” wants to make changes. Enter your password to allow this.", "“Meadow” would like to use passkeys from your web browser.", "“Meadow” would like to receive keystrokes from any application.",
    "“Meadow” would like to control this computer using accessibility features.", "“Meadow” is an app downloaded from the internet. Are you sure you want to open it?", "“Meadow” wants to use your confidential information stored in “login” in your keychain.",
    // Other words in an app's own name or after the first line.
    "“Meadow” would like to do something new.\nAllow “Meadow” to access your camera?", "Meadow would like to access the camera.", "“Meadow” would like to access the camera. “Claude” would like more.", "Allow “A” to access your camera? Allow “B” to administer your computer?",
    "Something else", "",
  ] { #expect(wide(never) == nil, "\(never)") }
}
@Test func theWiderYes() {
  func yes(_ buttons: [String], _ always: Bool) -> String? { Approval.yes(toWide: ask("", buttons), always: always).map { buttons[$0] } }
  #expect(yes(["Don’t Allow", "Allow Once", "Always Allow"], true) == "Always Allow" && yes(["Don’t Allow", "Allow Once", "Always Allow"], false) == "Allow Once")
  #expect(yes(["Don’t Allow", "Always Allow"], false) == nil && yes(["Don’t Allow", "Allow"], true) == "Allow" && yes(["Don't Allow", "OK"], false) == "OK")
  #expect(yes(["Don’t Allow", "Allow Full Access"], false) == "Allow Full Access" && yes(["Limit Access…", "Allow All Photos", "Don’t Allow"], true) == "Allow All Photos")
  // Without the no beside it, it isn't one of those questions.
  #expect(yes(["Cancel", "Always Allow"], true) == nil && yes(["Allow", "Allow", "Don’t Allow"], true) == nil && yes(["Deny", "Allow"], true) == nil && yes(["Don’t Allow", "Open"], true) == nil)
}
