import Foundation
@testable import Policy
import Testing

@Test func plainReportsGoAway() {
  for text in ["Opened Messages", "Opened Messages · Typed in Message", "3 steps · Pressed Send", "Cancelled it.", "Copied."] {
    #expect(Notice.passes(text, written: false), "\(text)")
  }
  for text in ["Sent the prompt.", "I’ve sent it.", "It’s open.", "Done.", "Opened Swoop’s settings.", "Turned off “Quick actions”.", "That’s done."] {
    #expect(Notice.passes(text, written: true, asked: "open messages and send the prompt"), "\(text)")
  }
}

@Test func whatIsForReadingStays() {
  for text in ["Which Maya do you mean?", "- Milk\n- Eggs", "144", "The library closes at 9.", "Check the oven", "I couldn’t find that button.", ""] {
    #expect(!Notice.passes(text, written: true, asked: "write a list on my screen"), "\(text)")
  }
  // They asked to be told, so even a short one is an answer.
  for asked in ["Did you send it?", "tell me when it’s sent", "Swoop, is Messages open", "show me what you did", "list my open apps", "What did you do?"] {
    #expect(!Notice.passes("Sent it to Maya.", written: true, asked: asked), "\(asked)")
  }
  #expect(!Notice.passes("Send it now?", written: false))
  #expect(!Notice.passes("Sent it.\nMaya answered that she is on her way.", written: true))
  #expect(!Notice.passes("Opened the page. " + String(repeating: "It says a lot about the plan. ", count: 6), written: true))
}

@Test func swoopFlipsItsOwnSwitches() {
  let vault = Vault(files: [])
  let asks: [(String, OwnSetting, Bool)] = [
    ("Only listen to my voice", .mine, true), ("turn off voice matching", .mine, false), ("stop only listening to me", .mine, false),
    ("listen to everyone again please", .mine, false), ("Turn on listening only to my voice", .mine, true),
    ("Turn off quick actions", .quick, false), ("turn on show my words while I dictate", .words, true),
    ("stop learning from my typing", .typing, false), ("Swoop, turn off auto-approve", .approve, false),
    ("switch my iPhone access off", .phone, false), ("disable continuous listening", .mic, false),
    ("turn off touch from my iPhone", .touch, false), ("turn on pressing my Mac's screen from my iPad", .touch, true),
    ("turn on dictation cleanup in your settings please", .polish, true), ("stop using Claude", .claude, false),
  ]
  for (said, setting, on) in asks {
    let found = Insight.parse(said, in: vault, front: nil)
    #expect(found == .own(setting, on: on), "\(said) gave \(String(describing: found))")
  }
  for said in ["turn on the mic", "turn off the lights", "turn off Bluetooth", "stop", "turn off wifi", "quit Claude", "turn on dark mode", "open Spotlight"] {
    if case .own = Insight.parse(said, in: vault, front: nil) { Issue.record("\(said) changed a setting") }
  }
}

@Test func claudeChangesOnlyWhatWasAskedFor() {
  #expect(Move.parse("set words on") == .set(.words, true) && Move.parse("set macMic off") == .set(.macMic, false))
  #expect(Move.parse("set access full") == .reach(.full) && Move.parse("set access everything") == nil)
  #expect(Move.parse("set words") == nil && Move.parse("set secrets on") == nil && Move.parse("set words maybe") == nil)
  #expect(OwnSetting.words.fits("can you show the words when I'm dictating") && OwnSetting.approve.fits("stop asking me to approve things"))
  #expect(OwnSetting.typing.fits("don't learn from what I type") && OwnSetting.phone.fits("don't let my iPhone in anymore"))
  // Words on a page aren't the request.
  for setting in OwnSetting.allCases { #expect(!setting.fits("reply to Maya about the picnic"), "\(setting)") }
  #expect(OwnReach.fits("give yourself full access") && !OwnReach.fits("open the first email"))
  // Claude is told every name it may use.
  let rules = Thinking.rules([])
  for setting in OwnSetting.allCases { #expect(rules.contains(setting.rawValue + " (")) }
  #expect(!rules.contains("SETTINGS"))
}

@Test func aFileOrAppMayBeNamedSwoop() {
  #expect(ActionPolicy.allowsApp("com.apple.finder", name: "Swoop"))
  #expect(!ActionPolicy.allowsApp("local.swoop.assistant", name: "Swoop"))
  #expect(!ActionPolicy.allowsApp("org.example.App", name: "SecurityAgent"))
}
