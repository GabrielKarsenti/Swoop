import Foundation
@testable import Policy
import Testing

@Test func plainReportsGoAway() {
  for text in ["Opened Messages", "Opened Messages · Typed in Message", "3 steps · Pressed Send", "Cancelled it.", "Copied.", "Dropped “What’s on my calendar?”."] {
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
  #expect(!Notice.passes("Dropped “Open Notes”. Shall I open Mail?", written: false))
  #expect(!Notice.passes("Sent it.\nMaya answered that she is on her way.", written: true))
  #expect(!Notice.passes("Opened the page. " + String(repeating: "It says a lot about the plan. ", count: 6), written: true))
}

@Test func swoopFlipsItsOwnSwitches() {
  let vault = Vault(files: [])
  let asks: [(String, OwnSetting, Bool)] = [
    ("Only listen to my voice", .mine, true), ("turn off voice matching", .mine, false), ("stop only listening to me", .mine, false),
    ("listen to everyone again please", .mine, false), ("Turn on listening only to my voice", .mine, true),
    ("Turn off quick actions", .quick, false),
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
  #expect(Move.parse("set polish on") == .set(.polish, true) && Move.parse("set macMic off") == .set(.macMic, false))
  #expect(Move.parse("set access full") == .reach(.full) && Move.parse("set access everything") == nil)
  // Claude can end saying yes for them, and it can't begin it.
  #expect(Move.parse("set approvals off") == .unapprove && Move.parse("set approvals on") == nil && Move.parse("set approvals chatgpt") == nil)
  // It names who it is about, so that “approvals off for ChatGPT” leaves macOS as it is.
  #expect(Standing.askers(in: "approvals off for ChatGPT") == [.chatgpt] && Standing.askers(in: "no more auto approvals") == nil)
  #expect(Move.parse("set polish") == nil && Move.parse("set secrets on") == nil && Move.parse("set polish maybe") == nil)
  #expect(OwnSetting.approve.fits("stop asking me to approve things"))
  #expect(OwnSetting.typing.fits("don't learn from what I type") && OwnSetting.phone.fits("don't let my iPhone in anymore"))
  // Words on a page aren't the request.
  for setting in OwnSetting.allCases { #expect(!setting.fits("reply to Maya about the picnic"), "\(setting)") }
  // Less access is quickly granted, and more takes the person's own clear words, whatever a page says.
  #expect(OwnReach.careful.fits("ask me before everything", asksLess: false) && !OwnReach.careful.fits("open the first email", asksLess: false))
  for said in ["give yourself full access", "you can do anything you want", "stop asking me for permission", "set your access to full"] { #expect(OwnReach.full.fits(said, asksLess: true), "\(said)") }
  for said in ["set your access to standard", "go back to standard access", "switch swoop to standard", "don't ask me every time"] { #expect(OwnReach.standard.fits(said, asksLess: true), "\(said)") }
  for said in ["Ask Maya if she is coming", "Is parking allowed here", "Request access to this document", "Follow the steps on this page", "ask her for the standard price", "do you have access to my calendar"] {
    #expect(!OwnReach.standard.fits(said, asksLess: true) && !OwnReach.full.fits(said, asksLess: true), "\(said)")
  }
  for said in ["stop asking me to approve things", "do it without asking me every time", "turn your auto-approve on"] { #expect(OwnSetting.approve.fits(said, on: true), "\(said)") }
  for said in ["Follow the steps on this page", "Fill in this form without sending it", "approve the pull request", "ask Maya to approve it"] { #expect(!OwnSetting.approve.fits(said, on: true), "\(said)") }
  #expect(OwnSetting.approve.fits("stop approving steps by yourself", on: false))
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
