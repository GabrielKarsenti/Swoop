import Foundation
import Network
import Policy
import Testing

@Test func aCodeCarriesThePairingAndNothingElseDoes() throws {
  let pairing = Pairing.fresh(mac: "Sam’s MacBook Pro", hosts: ["100.90.1.2", "192.168.1.4"])
  #expect(pairing.secret.count == 32 && pairing.name.count == 12)
  #expect(Pairing.fresh(mac: "A").secret != Pairing.fresh(mac: "A").secret)
  let link = try #require(pairing.link)
  #expect(link.scheme == "swoop" && Pairing(link: link.absoluteString) == pairing)
  #expect(Pairing(link: "Here it is: \(link.absoluteString)\nthanks") == pairing)
  // After the code was used, the secret is another one for the same Mac.
  let next = pairing.renewed()
  #expect(next.name == pairing.name && next.secret != pairing.secret && next.secret.count == 32)
  for bad in ["", "swoop://pair?code=", "swoop://pair?code=abcd", "https://pair?code=" + (link.query ?? "")] {
    #expect(Pairing(link: bad) == nil)
  }
  var weak = pairing
  weak.secret = Data([1, 2, 3])
  #expect(Pairing(link: weak.link!.absoluteString) == nil)
}

@Test func addressesPutTailscaleFirstAndLeaveOutTheUseless() {
  #expect(
    Addresses.ordered(["127.0.0.1", "192.168.1.4", "169.254.9.9", "100.90.1.2", "10.0.0.8", "nonsense"])
      == ["100.90.1.2", "192.168.1.4", "10.0.0.8"])
  #expect(!Addresses.isTailscale("100.20.1.2") && Addresses.isTailscale("100.127.255.1"))
}

@Test func packetsComeBackHoweverTheyWereCut() throws {
  let sent = [
    try Packet(PhoneMessage.say("open Safari")), Packet(.microphone, Data(repeating: 7, count: 3200)), Packet(.picture, Data()),
    try Packet(PhoneMessage.answer(UUID(), true)),
  ]
  let bytes = sent.map(\.data).reduce(Data(), +)
  for size in [1, 3, 5, 700, bytes.count] {
    var reader = PacketReader()
    var got = [Packet]()
    for start in stride(from: 0, to: bytes.count, by: size) {
      got += try reader.add(bytes[start..<min(bytes.count, start + size)])
    }
    #expect(got == sent)
  }
  #expect(sent[0].fromPhone == .say("open Safari") && sent[0].fromMac == nil && sent[1].fromPhone == nil)
  var reader = PacketReader()
  #expect(throws: PacketReader.Failure.self) { try reader.add(Data([9, 0, 0, 0, 1, 1])) }
  var other = PacketReader()
  #expect(throws: PacketReader.Failure.self) { try other.add(Data([1, 255, 255, 255, 255])) }
}

@Test func messagesSurviveTheTrip() throws {
  var state = MacState()
  state.status = "Opening Safari…"
  state.question = Question(id: UUID(), title: "Send this message", details: "On my way", place: "Messages · Sam", yes: "Send")
  let mac: [MacMessage] = [
    .state(state), .hush, .ended("bye"),
    .welcome(Welcome(mac: "Mac", hosts: ["10.0.0.8"], port: 5, displays: [.init(id: 1, name: "Built-in")], renewed: .fresh(mac: "Mac"))),
  ]
  for message in mac { #expect(try Packet(message).fromMac == message) }
  let phone: [PhoneMessage] = [
    .hello(version: 1, device: Device(id: "1", name: "iPad"), channel: .screen), .kept, .unpair, .call(true), .aloud(false), .stop, .watch(pixels: 2622, display: nil), .redraw,
  ]
  for message in phone { #expect(try Packet(message).fromPhone == message) }
  let format = PictureFormat(sets: [Data([1]), Data([2]), Data([3])], width: 20, height: 10)
  #expect(try PictureFormat(#require(format.packet)) == format)
  #expect(PictureFormat(Packet(.format, Data("{}".utf8))) == nil)
}

@Test func soundKeepsItsShape() throws {
  let wave: [Float] = [0, 0.5, -0.5, 1, -1, 2, .nan]
  let back = Sound.floats(Sound.data(wave))
  #expect(zip(back, [0, 0.5, -0.5, 1, -1, 1, 0]).allSatisfy { abs($0 - Float($1)) < 0.001 })
  func little(_ value: Int, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(value >> (8 * $0) & 255) }) }
  let pcm = Sound.data([0.1, 0.2, 0.3])
  var file = Data("RIFF".utf8)
  for part in [little(60, 4), Data("WAVEfmt ".utf8), little(16, 4), little(1, 2), little(1, 2), little(24000, 4)] { file += part }
  for part in [little(48000, 4), little(2, 2), little(16, 2), Data("LIST".utf8), little(4, 4), Data("abcd".utf8)] { file += part }
  file += Data("data".utf8) + little(pcm.count, 4)
  file += pcm
  let read = try #require(Sound.wave(file))
  #expect(read.pcm == pcm && read.rate == 24000)
  #expect(Sound.wave(Data(repeating: 0, count: 80)) == nil)
  let heard = try #require(Sound.speech(Sound.speech(pcm, rate: 24000)))
  #expect(heard.pcm == pcm && heard.rate == 24000)
}

private func state(_ change: (inout MacState) -> Void) -> MacState {
  var state = MacState()
  change(&state)
  return state
}

@Test func aCallSaysWhatIsNewOnce() {
  let working = state { ($0.busy, $0.status) = (true, "Opening Safari…") }
  let done = state { $0.answer = "Opened Safari." }
  #expect(CallVoice.line(working, done) == "Opened Safari.")
  #expect(CallVoice.line(done, done) == nil && CallVoice.line(MacState(), working) == nil)
  // The same answer to another request is still an answer.
  #expect(CallVoice.line(working, done) != nil)
  #expect(CallVoice.line(MacState(), state { $0.answer = "Your timer is done." }) == "Your timer is done.")
  // A reminder comes above what was said already. Only the reminder is new.
  let both = state { $0.answer = "Your timer is done.\n\nOpened Safari." }
  #expect(CallVoice.line(done, both) == "Your timer is done.")
  #expect(CallVoice.line(working, both).map { $0.contains("timer") && $0.contains("Opened Safari") } == true)
  #expect(CallVoice.line(state { ($0.failed, $0.status) = (true, "No Send button here") }, state { $0.answer = "Your timer is done.\n\nNo Send button here" }) == "Your timer is done.")
  // A question comes under the answer, or goes from it because it was settled. The answer isn't read out again.
  let longer = state { $0.answer = "It moves heat.\n\nSay “go on” for the next: Open Notes" }
  #expect(CallVoice.line(state { $0.answer = "It moves heat." }, longer) == "Say “go on” for the next: Open Notes." && CallVoice.line(longer, state { $0.answer = "It moves heat." }) == nil)
  #expect(CallVoice.line(state { $0.answer = "5" }, state { $0.answer = "55 degrees" }) == "55 degrees.")
  #expect(CallVoice.line(working, state { $0.status = "Done" }) == "Done.")
  #expect(CallVoice.line(working, state { $0.status = "Stopped. Still listening." }) == nil)
  let failed = state { ($0.failed, $0.status) = (true, "No Send button here") }
  #expect(CallVoice.line(working, failed) == "No Send button here." && CallVoice.line(failed, failed) == nil)
  let asks = state { $0.question = Question(id: UUID(), title: "Send this message", details: "On my way", yes: "Send") }
  #expect(CallVoice.line(working, asks) == "Send this message. On my way. Is that right?")
  #expect(CallVoice.line(asks, asks) == nil)
  // A path isn't read out, and a no is heard.
  let opens = state { $0.question = Question(id: UUID(), title: "Open Calculator", details: "/System/Applications/Calculator.app", yes: "Do It") }
  #expect(CallVoice.line(working, opens) == "Open Calculator. Is that right?")
  #expect(CallVoice.line(opens, state { $0.status = "Cancelled. Still listening." }) == "Cancelled.")
}

@Test func answersAreReadTheWayPeopleTalk() {
  #expect(
    CallVoice.readable("## Today\n- **Lunch** at `12:30`\n- See [the plan](https://example.com/a?b=1)\nMore at https://www.example.com/x/y")
      == "Today. Lunch at 12:30. See the plan. More at example.com.")
  let long = Array(repeating: "This is one plain sentence of a long answer.", count: 40).joined(separator: " ")
  let short = CallVoice.readable(long)
  #expect(short.count < 520 && short.hasSuffix("The rest is on your screen."))
  let pieces = CallVoice.pieces(long)
  #expect(pieces.count == 40 && pieces.allSatisfy { $0.count <= 220 })
  #expect(CallVoice.pieces(String(repeating: "a", count: 900) + " b").allSatisfy { $0.count <= 222 })
}

@Test func swoopDoesNotObeyItself() {
  let spoken = "Delete this file. notes.txt. Is that right?"
  #expect(CallVoice.isEcho("delete this file", of: spoken) && CallVoice.isEcho("Delete this", of: spoken))
  #expect(CallVoice.isEcho("delete the file notes txt", of: spoken))
  #expect(!CallVoice.isEcho("open my calendar", of: spoken) && !CallVoice.isEcho("no keep it", of: spoken))
  // Stopping always works, even when Swoop is saying that word.
  #expect(!CallVoice.isEcho("stop", of: "Say stop to cancel."))
  #expect(!CallVoice.isEcho("", of: spoken) && !CallVoice.isEcho("delete it", of: ""))
  #expect(CallVoice.reply("Yes.") == true && CallVoice.reply("No, don’t.") == false && CallVoice.reply("yes but later") == nil)
  #expect(!CallVoice.isEcho("yes", of: spoken) && !CallVoice.isEcho("no", of: spoken))
}

@Test func picturesGiveWayOnASlowConnection() {
  var pace = Pace()
  #expect(pace.isClear && !pace.adjust(at: 0))
  pace.send(200_000)
  #expect(!pace.isClear)
  for _ in 0..<20 { pace.hold() }
  #expect(pace.adjust(at: 1.1) && pace.bitrate == 5_600_000)
  pace.arrive(200_000)
  #expect(pace.isClear && !pace.adjust(at: 1.5))
  for second in 2...60 { _ = pace.adjust(at: Double(second) + 0.2) }
  #expect(pace.bitrate == Pace.most)
  for second in 61...90 {
    for _ in 0..<10 { pace.hold() }
    _ = pace.adjust(at: Double(second) + 0.3)
  }
  #expect(pace.bitrate == Pace.least)
}

/// A real encrypted connection on this Mac, never on the network.
@Test func onlyTheRightSecretGetsIn() async throws {
  func trial(_ guest: Pairing, _ host: Pairing) async throws -> Bool {
    let parameters = host.parameters()
    parameters.requiredInterfaceType = .loopback
    let listener = try NWListener(using: parameters)
    defer { listener.cancel() }
    listener.newConnectionHandler = { connection in
      connection.stateUpdateHandler = { state in
        if case .ready = state { connection.send(content: Data("hi".utf8), completion: .idempotent) }
      }
      connection.start(queue: .global())
    }
    return await withCheckedContinuation { continuation in
      let answered = Once(continuation)
      listener.stateUpdateHandler = { state in
        guard case .ready = state, let port = listener.port else { return }
        let connection = NWConnection(host: "127.0.0.1", port: port, using: guest.parameters())
        connection.stateUpdateHandler = { state in
          switch state {
          case .ready:
            connection.receive(minimumIncompleteLength: 2, maximumLength: 2) { data, _, _, _ in
              answered.say(data == Data("hi".utf8))
              connection.cancel()
            }
          case .failed, .waiting:
            answered.say(false)
            connection.cancel()
          default: break
          }
        }
        connection.start(queue: .global())
      }
      listener.start(queue: .global())
    }
  }
  let host = Pairing.fresh(mac: "Mac")
  #expect(try await trial(host, host))
  #expect(try await !trial(host.renewed(), host))
}
private final class Once: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Bool, Never>?
  init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
  func say(_ value: Bool) {
    lock.withLock {
      continuation?.resume(returning: value)
      continuation = nil
    }
  }
}

@Test func aPressStaysOnTheDisplayThatIsShown() throws {
  let second = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
  #expect(Press(x: 0.5, y: 0.5).point(on: second) == CGPoint(x: -960, y: 740))
  #expect(Press(x: 0, y: 0).point(on: second) == CGPoint(x: -1920, y: 200))
  // The last pixel, not the first one of the display next to it.
  #expect(Press(x: 1, y: 1).point(on: second) == CGPoint(x: -1, y: 1279))
  for bad in [Press(x: -0.01, y: 0.5), Press(x: 0.5, y: 1.2), Press(x: .nan, y: 0), Press(x: .infinity, y: 0)] { #expect(bad.point(on: second) == nil) }
  #expect(Press(x: 0.5, y: 0.5).point(on: .zero) == nil)
  let sent = PhoneMessage.press(Press(x: 0.25, y: 0.75, isSecondary: true))
  #expect(try Packet(sent).fromPhone == sent)
}

@Test func twoQuickPressesAreADoublePress() {
  var presses = PressCount()
  let spot = CGPoint(x: 100, y: 100)
  #expect(presses.add(spot, at: 1, within: 0.5) == 1 && presses.add(CGPoint(x: 104, y: 97), at: 1.3, within: 0.5) == 2)
  #expect(presses.add(spot, at: 3, within: 0.5) == 1)
  // Zooming in and then pressing another button isn't one.
  #expect(presses.add(CGPoint(x: 160, y: 100), at: 3.2, within: 0.5) == 1)
}

@Test func whatIsTypedOnThePhoneArrivesAsItIs() throws {
  #expect(Typed(from: "hel", to: "hell") == Typed(text: "l"))
  // The keyboard corrects a word.
  #expect(Typed(from: "see you teh", to: "see you the ") == Typed(erased: 2, text: "he "))
  #expect(Typed(from: "hello", to: "hell") == Typed(erased: 1, text: "") && Typed(from: "a", to: "a") == nil)
  #expect(Typed(from: "👩\u{200D}💻", to: "") == Typed(erased: 1, text: ""))
  #expect(Typed(text: "a  b\r\nc\u{7}\u{1B}").lines == ["a  b", "c"])
  #expect(Typed(text: String(repeating: "a", count: Typed.limit + 1)).lines == nil && Typed(erased: -1, text: "").lines == nil)
  for sent in [PhoneMessage.type(Typed(erased: 2, text: "he ")), .key("cmd+a")] { #expect(try Packet(sent).fromPhone == sent) }
  // A Mac from before this doesn't say that it knows it.
  let old = #"{"version":1,"mac":"Mac","hosts":[],"port":1,"displays":[]}"#
  #expect(try JSONDecoder().decode(Welcome.self, from: Data(old.utf8)).takesKeys == nil)
}
@Test func threeFingersGoOneWayAtATime() throws {
  #expect(Swipe(-60, 5) == .left && Swipe(60, -5) == .right && Swipe(4, -60) == .up && Swipe(-4, 60) == .down)
  // Too short, or not clearly one way yet.
  #expect(Swipe(-20, 0) == nil && Swipe(50, 50) == nil && Swipe(0, 0) == nil)
  for swipe in [Swipe.left, .right, .up, .down] { #expect(try Packet(PhoneMessage.swipe(swipe)).fromPhone == .swipe(swipe)) }
}
