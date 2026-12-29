import Foundation
import Testing

@testable import Policy

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let later = now.addingTimeInterval(7200)

@Test func noctalIsHeard() {
  for (said, wish) in [
    ("Turn off Noctal", AwakeWish.noctal(false, nil)), ("Stop Noctal.", .noctal(false, nil)), ("Swoop, turn Noctal on", .noctal(true, nil)),
    ("Turn on Noctal for two hours", .noctal(true, AwakeRule(until: later))), ("keep Noctal on until Claude is done, then sleep", .noctal(true, AwakeRule(whenDone: true, thenSleep: true))),
    ("start Noctal until I turn it off", .noctal(true, AwakeRule())),
    ("turn on nocta for two hours", .noctal(true, AwakeRule(until: later))), ("Turn off Noctile", .noctal(false, nil)), ("turn off knock tall", .noctal(false, nil)), ("Stop nocturnal", .noctal(false, nil)),
    ("Turn off Noctilux.", .noctal(false, nil)), ("Turn on not all for two hours.", .noctal(true, AwakeRule(until: later))), ("Keep Knoxalon until Claude is done.", .noctal(true, AwakeRule(whenDone: true))),
    ("Is Noctilon?", .ask), ("What is Noctilon?", .ask), ("How long will nocturne stay on?", .ask), ("Open not tall settings", .open(.settings)), ("Open nocturne", .open(nil)),
    ("Quit Noctal", .noctal(false, nil)), ("close Noctal please", .noctal(false, nil)),
    ("Open Noctal", .open(nil)), ("Swoop, show me the Noctal app", .open(nil)), ("open nocturnal", .open(nil)),
    ("Open Noctal’s settings", .open(.settings)), ("open Noctal settings", .open(.settings)), ("show me the settings of Noctal", .open(.settings)),
    ("show me Noctal’s usage", .open(.usage)), ("open the Noctal token usage", .open(.usage)), ("open Noctal chats", .open(.chats)),
    ("open Noctal for iPhone", .open(.phone)), ("Pair Noctal with my iPhone", .open(.phone)), ("show me the Noctal pairing code", .open(.phone)),
    ("Is Noctal on?", .ask), ("is Noctal still running right now?", .ask), ("What’s Noctal doing?", .ask), ("How long will Noctal stay on for?", .ask), ("When does Noctal stop?", .ask),
    ("Is my Mac still awake?", .ask), ("will my Mac stay awake", .ask), ("How long does my Mac stay awake?", .ask), ("are you keeping my Mac awake?", .ask),
  ] { #expect(AwakeWish.parse(said, at: now) == wish, "\(said)") }
  for said in ["What is Noctal", "Turn off Noctal for two hours", "Turn on Noctal for the party", "Open Noctal and turn it on", "Open the Noctal folder", "Quit knocking", "Type turn off Noctal", "Turn off the notch", "Turn off knocking", "Is Noctal any good?", "Is my Mac on?", "When does the show stop?"] {
    #expect(AwakeWish.parse(said, at: now) == nil, "\(said)")
  }
}

/// Nobody can list every way to mishear a name, so the rest is a hint for whoever thinks about it.
@Test func aNameLikeNoctalIsPassedOnAsAGuess() {
  for said in ["Turn off nightfall.", "Is Nigh Tall on?", "Turn on night tall for two hours.", "open knuckle", "Open neutral settings.", "How long will Naxal stay on?", "Keep nozzle on until Claude is done"] {
    #expect(AwakeWish.parse(said) == nil && !AwakeWish.namesNoctal(in: said), "\(said)")
    #expect(AwakeWish.isNamed(in: said) && Reminder.line(for: said).contains("may be Noctal, misheard"), "\(said)")
    #expect(!Reminder.line(for: said, turn: 2).contains("Noctal"))
  }
  #expect(!Reminder.line(for: "Turn on Noctal and open Claude").contains("misheard"))
  for said in ["Open Notes.", "open a new tab", "Open new email", "Turn on night shift", "Turn off notifications", "Turn on night light", "Is Nathan on?", "Open Netflix", "Turn off Netflix", "Show me the news", "open Numbers", "Nothing at all"] {
    #expect(!AwakeWish.mayNameNoctal(in: said) && !Reminder.line(for: said).contains("Noctal"), "\(said)")
  }
}
@Test func longerRequestsKnowWhatNoctalIs() {
  for said in ["Turn on Noctal and open Claude", "open noctal and tell me how long it stays on", "Is Noctile on? If not, turn it on."] {
    #expect(AwakeWish.isNamed(in: said) && Reminder.line(for: said).contains("Noctal is your own part"), "\(said)")
    #expect(!Reminder.line(for: said, turn: 2).contains("Noctal is your own part"))
  }
  for said in ["Write about nocturnal animals", "open Notes and write that I knocked", "keep my Mac awake and open Claude"] {
    #expect(!AwakeWish.namesNoctal(in: said) && !Reminder.line(for: said).contains("Noctal"), "\(said)")
  }
}

@Test func aRuleSaysItself() {
  #expect(NoctalRule(minutes: 120).story == "for 2 hours" && NoctalRule().story == "until you turn it off")
  #expect(NoctalRule(AwakeRule(whenDone: true, thenSleep: true), minutes: 1440).story == "for 1 day, or until Claude and Codex are done")
}

@Test func anOlderMacOrPhoneStillUnderstands() throws {
  var care = MacCare()
  #expect(String(decoding: try JSONEncoder().encode(care), as: UTF8.self).contains("noctal") == false)
  care.noctal = NoctalState()
  let packet = try Packet(.care(care))
  #expect(packet.fromMac == .care(care))
  #expect(try Packet(.noctal(.hotspot(name: "a", password: "b"))).fromPhone == .noctal(.hotspot(name: "a", password: "b")))
}
