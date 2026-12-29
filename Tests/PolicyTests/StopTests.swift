import Testing
@testable import Policy

/// One word more every 0.3 s, the way it is heard, each of them first as a part of itself.
private func heard(_ text: String, urgent: Bool = false, pieces: Bool = true) -> [Heard] {
  var ear = Ear(eager: .none) { _ in false }
  ear.attend()
  (ear.isBusy, ear.isUrgent) = (true, urgent)
  let words = text.split(separator: " ").map(String.init)
  var (events, time) = ([Heard](), 0.0)
  for n in 1...words.count {
    let before = words[..<(n - 1)].joined(separator: " ")
    for k in pieces ? [2, 4, words[n - 1].count] : [words[n - 1].count] where k <= words[n - 1].count {
      time += pieces ? 0.09 : 0.25
      events += ear.hear((before + " " + words[n - 1].prefix(k)).trimmingCharacters(in: .whitespaces), at: time, ended: false)
    }
  }
  return events + ear.hear(text, at: time + 0.7, ended: true)
}
@Test func whatStopIsAbout() {
  for pieces in [true, false] {
    // “Stop the task” and “no, stop” are nothing but a stop.
    for text in ["Stop the task", "Cancel the request", "No, stop!", "Wait, stop", "Stop, stop, stop", "Stop right now", "Stop doing that", "Please stop doing that", "No, never mind"] {
      #expect(heard(text, pieces: pieces) == [.stop], "\(pieces) \(text) \(heard(text, pieces: pieces))")
    }
    // Nothing else is left to do after these.
    for text in ["Stop deleting them", "Stop, that’s the wrong page", "Stop, I need to change the last line first", "Stop sending it to Sam", "Stop typing in there", "Never mind, I found it", "Stop. That was the wrong one.", "Swoop, stop, not this one", "No, stop sending that", "Quit deleting those", "Stop the email to Sam, it has a mistake", "Stop, don't send it"] {
      #expect(heard(text, pieces: pieces) == [.stop], "\(pieces) \(text) \(heard(text, pieces: pieces))")
      #expect(Ear.onlyStops(text), "\(text)")
    }
    // Speech and quick typing often come without the comma, and “this email” is the one it writes.
    for text in [
      "Stop you're deleting the wrong ones", "stop youre deleting the wrong ones", "stop dont send it", "Stop don’t send it", "stop that's wrong", "stop it's wrong", "stop its wrong", "stop not that one", "stop I need to change something", "stop we have to wait for Maya", "Stop wait", "stop wait a second",
      "Never mind I found it", "Cancel that it's the wrong page", "Stop I don't want that", "No stop you are in the wrong folder", "stop that is the wrong file", "Cancel this email", "Cancel that email", "Cancel this message please", "Stop this message", "Cancel this order", "Cancel that payment", "Stop this upload",
      "Stop that download", "Cancel this post", "Cancel that request", "Cancel this step", "Cancel that action", "Cancel this job", "Stop this process", "Cancel this one", "Stop that one", "Cancel those orders", "Stop these uploads", "Cancel this email right now", "Cancel this email to Sam", "Cancel that reply, it's wrong",
    ] {
      #expect(heard(text, pieces: pieces) == [.stop], "\(pieces) \(text) \(heard(text, pieces: pieces))")
      #expect(Ear.onlyStops(text), "\(text)")
    }
    // And here something is.
    for text in ["Stop I meant the other one", "stop I want you to write Sam first", "Cancel this one and open Notes"] {
      let all = heard(text, pieces: pieces)
      #expect(all.first == .stop && all.count == 2, "\(pieces) \(text) \(all)")
      #expect(!Ear.onlyStops(text), "\(text)")
    }
    // The words after it belong to it.
    for text in ["Stop notifications from Slack", "Stop Instagram", "Stop YouTube", "Cancel waiting for Maya", "Stop after this one", "Stop West Side Story", "Stop itunes"] { #expect(!heard(text, pieces: pieces).contains(.stop), "\(pieces) \(text) \(heard(text, pieces: pieces))") }
    #expect(!Ear.onlyStops("Cancel this email subscription") && !Ear.onlyStops("Cancel this meeting") && !Ear.onlyStops("Stop this song"))
    for text in ["Cancel that and open Notes", "Cancel those and start again", "Stop, I meant the other one", "Stop, open the second one instead", "Stop, what are you doing?", "Stop, not this one, the other one", "Stop deleting them, archive them", "Stop, I want you to write Sam first"] {
      let all = heard(text, pieces: pieces)
      #expect(all.first == .stop && all.count == 2, "\(pieces) \(text) \(all)")
      #expect(!Ear.onlyStops(text), "\(text)")
    }
    for text in ["Stop watching the gate", "Stop waiting for Maya", "Cancel my timer", "Cancel that timer", "Stop approving what ChatGPT asks", "Stop the music", "Stop telling me when Claude waits", "Cancel the reminder about the oven", "Stop accepting", "Stop reminding me about the oven", "Quit Safari", "Stop auto approving", "Stop notifying me about Claude", "Cancel those reminders", "Stop the timer for the oven", "Cancel my order from yesterday"] {
      #expect(heard(text, pieces: pieces) == [.command(text, done: [])], "\(pieces) \(text) \(heard(text, pieces: pieces))")
      #expect(!Ear.onlyStops(text), "\(text)")
    }
    #expect(heard("Stop everything", pieces: pieces) == [.halt] && heard("Stop", pieces: pieces) == [.stop] && heard("Cancel that", pieces: pieces) == [.stop])
  }
  // While “Sending in 3…” counts, the first word is enough.
  for text in ["Stop watching the gate", "Stop the message", "Stop"] { #expect(heard(text, urgent: true, pieces: false).first == .stop, "\(text)") }
  // “Stop”, a moment of thinking, “watching the gate”: the request ends, and the watch still has to.
  var ear = Ear(eager: .none) { _ in false }
  ear.attend()
  ear.isBusy = true
  _ = ear.hear("Stop", at: 1, ended: false)
  #expect(ear.hear("Stop", at: 1.5, ended: false) == [.stop])
  #expect(ear.hear("Stop watching the gate", at: 3, ended: true) == [.command("Stop watching the gate", done: [])])
  #expect(!heard("Stopwatch for ten minutes").contains(.stop) && !heard("Cancellation email from Sam, open it").contains(.stop))
}
/// The same with nothing to stop.
private func idle(_ text: String, working: Bool = false) -> [Heard] {
  var ear = Ear(eager: .none) { _ in false }
  ear.attend()
  ear.isWorking = working
  let words = text.split(separator: " ").map(String.init)
  var events = [Heard]()
  for n in words.indices { events += ear.hear(words[...n].joined(separator: " "), at: Double(n) * 0.3, ended: false) }
  return events + ear.hear(text, at: Double(words.count) * 0.3 + 0.7, ended: true)
}
@Test func withNothingToStopItIsARequest() {
  for text in [
    "Stop recording", "Stop playing music", "Stop sharing my screen", "Cancel this meeting", "Cancel dinner with Sam tonight", "Cancel tomorrow's reminder", "Cancel both timers", "Cancel my order", "Cancel the order", "Stop the upload", "Stop Spotify", "Cancel the 3 pm call", "Quit Spotify", "Stop the car wash booking",
  ] { #expect(idle(text) == [.command(text, done: [])], "\(text) \(idle(text))") }
  // About something else than the running request, whatever that is.
  for text in ["Stop Spotify", "Cancel dinner with Sam tonight", "Cancel both timers", "Cancel tomorrow's reminder", "Cancel my order from yesterday", "Quit Spotify", "Cancel Netflix", "Stop everyone's timer"] {
    #expect(idle(text, working: true) == [.command(text, done: [])] && heard(text) == [.command(text, done: [])], "\(text) \(idle(text, working: true)) \(heard(text))")
    #expect(!Ear.onlyStops(text), "\(text)")
  }
  // “Stop”, a moment, “recording”: there is nothing to stop, so the whole sentence counts.
  for (first, text) in [("Stop", "Stop recording"), ("Cancel", "Cancel my order"), ("Cancel this", "Cancel this meeting")] {
    var ear = Ear(eager: .none) { _ in false }
    ear.attend()
    let events = [1.0, 1.4, 1.8].flatMap { ear.hear(first, at: $0, ended: false) } + ear.hear(text, at: 3, ended: true)
    #expect(events == [.command(text, done: [])], "\(text) \(events)")
  }
  // Without something that runs, nobody can tell where a sentence begins.
  #expect(idle("Stop its notifications") == [.command("Stop its notifications", done: [])] && idle("Cancel this email") == [.command("Cancel this email", done: [])])
  // And these are only about what runs.
  #expect(idle("Stop everything") == [.halt] && idle("Stop everything", working: true) == [.halt])
  for text in ["Stop", "Cancel that", "Never mind", "Stop, that's wrong", "Stop it", "Stop. That was the wrong one."] { #expect(idle(text).first == .stop && idle(text, working: true).first == .stop, "\(text) \(idle(text))") }
  for text in ["Stop recording", "Stop writing", "Cancel the order", "Stop what you're doing", "Cancel them", "Stop now"] { #expect(idle(text, working: true) == [.stop], "\(text) \(idle(text, working: true))") }
}
@Test func lessIsHeardAtAnyTime() {
  // The mic has been on for a while, and nobody talks to Swoop.
  var ear = Ear(eager: .none) { _ in false }
  ear.attend()
  _ = ear.hear("open notes", at: 1, ended: true)
  for (n, text) in ["Stop approving", "Stop watching ChatGPT", "Cancel my timer", "Stop approving ChatGPT", "Pause everything", "Stop watching"].enumerated() {
    #expect(ear.hear(text, at: 100 + Double(n) * 20, ended: true) == [.command(text, done: [])], "\(text)")
  }
  for (n, text) in ["The bus stops here", "I approve of that", "We should cancel the trip", "He never stops talking"].enumerated() {
    let events = ear.hear(text, at: 500 + Double(n) * 20, ended: true)
    #expect(events == [.ignored(text)], "\(text) \(events)")
  }
}
@Test func noFirstStepWhileSomethingRuns() {
  // Its first step would be left out, and the rest would land in the wrong app.
  func early(_ set: (inout Ear) -> Void) -> [Heard] {
    var ear = Ear { ["notes", "chrome"].contains(Rules.normal($0)) }
    ear.attend()
    set(&ear)
    let words = "open chrome and scroll down".split(separator: " ").map(String.init)
    var events = [Heard]()
    for n in words.indices { events += ear.hear(words[...n].joined(separator: " "), at: Double(n) * 0.4, ended: false) + ear.hear(words[...n].joined(separator: " "), at: Double(n) * 0.4 + 0.2, ended: false) }
    return events + ear.hear("open chrome and scroll down", at: 3, ended: true)
  }
  func isEarly(_ event: Heard) -> Bool { if case .early = event { true } else { false } }
  #expect(early { _ in }.contains(where: isEarly))
  for set in [{ $0.isBusy = true }, { $0.isUrgent = true }] as [(inout Ear) -> Void] { #expect(early(set) == [.command("open chrome and scroll down", done: [])], "\(early(set))") }
}
@Test func stoppingTakesTheYesBack() {
  for (first, deed, seconds) in [
    ("Delete the 8 old screenshots", Deed.delete, ["Stop deleting them", "No more deleting", "Please stop deleting", "Quit deleting them"]),
    ("Accept the invite from Sam", .accept, ["Stop accepting", "Stop accepting invites"]),
  ] {
    #expect(Asked.read(first).times[deed] != nil, "\(first)")
    for second in seconds { #expect(Asked.read(first + "\n" + second).times[deed] == nil, "\(first) / \(second)") }
  }
  // Words that only have “stop” in them take nothing back.
  #expect(Asked.read("Delete the 8 old screenshots\nThe bus stop picture too").times[.delete] != nil)
}
