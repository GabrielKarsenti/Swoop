import Foundation
import Testing

@testable import Policy

private let utc: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  return calendar
}()
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
  utc.date(from: DateComponents(year: 2026, month: 5, day: day, hour: hour, minute: minute))!
}

@Test func keepingAwakeIsHeard() {
  let now = at(4, 14, 10)
  for (said, wish) in [
    ("Keep my Mac awake", AwakeWish.keep(AwakeRule())),
    ("please keep the computer on until I turn it off.", .keep(AwakeRule())),
    ("Keep my Mac awake for two hours", .keep(AwakeRule(until: now.addingTimeInterval(7200)))),
    ("Don’t let my Mac sleep for 30 minutes", .keep(AwakeRule(until: now.addingTimeInterval(1800)))),
    ("keep my mac awake until 6 pm and then put it to sleep", .keep(AwakeRule(until: at(4, 18), thenSleep: true))),
    ("Keep my Mac awake until Claude is done", .keep(AwakeRule(whenDone: true))),
    ("keep my laptop awake until Claude and Codex finish, then sleep", .keep(AwakeRule(whenDone: true, thenSleep: true))),
    ("keep my mac awake while claude is working", .keep(AwakeRule(whenDone: true))),
    ("Let my Mac sleep", .allow), ("stop keeping my Mac awake", .allow),
    ("Put my Mac to sleep", .sleep), ("Swoop, put the computer to sleep now", .sleep),
    ("Lock my Mac", .lock), ("lock the screen", .lock),
  ] { #expect(AwakeWish.parse(said, at: now, in: utc) == wish, "\(said) → \(String(describing: AwakeWish.parse(said, at: now, in: utc)))") }
  for said in [
    "Keep it", "go to sleep", "Lock it", "keep my Mac awake until the movie ends", "Keep my Mac clean", "How do I keep my Mac awake", "Tell Maya to lock the door",
    "Why does my Mac sleep", "Keep my Mac awake for the party", "Let it go", "Type keep my Mac awake",
  ] { #expect(AwakeWish.parse(said, at: now, in: utc) == nil, "\(said)") }
  #expect(Later.parse("In 20 minutes put my Mac to sleep") == Later(.after(1200), "Put my Mac to sleep", says: false))
}

@Test func theLockIsSeenOnNewSystemsToo() {
  #expect(LockState.isLocked(session: nil, console: false))
  #expect(!LockState.isLocked(session: ["kCGSSessionOnConsoleKey": true], console: false))
  #expect(!LockState.isLocked(session: ["kCGSSessionOnConsoleKey": true], console: nil))
  #expect(LockState.isLocked(session: ["CGSSessionScreenIsLocked": true], console: nil))
  // macOS 27 left it out of the session.
  #expect(LockState.isLocked(session: ["kCGSSessionOnConsoleKey": true], console: true))
  #expect(LockState.isLocked(session: ["kCGSSessionOnConsoleKey": false], console: false))
  var tries = UnlockTries()
  for _ in 0..<4 { tries.missed() }
  #expect(!tries.isOver)
  tries.missed()
  #expect(tries.isOver)
  tries.opened()
  #expect(!tries.isOver)
}

@Test func planLimitsAreRead() {
  let now = at(4, 12)
  let text = "You are currently using your subscription\n\nCurrent session: 17% used · 2h 33m of 5h · resets May 4 at 3:50pm (UTC)\nCurrent week (all models): 46% used · day 7 of 7 · resets May 6 at 10pm (UTC)\nCurrent week (Fable): 1% used · resets May 6 at 10pm (UTC)\n\n  95%  Start fresh"
  #expect(PlanLimit.claude(text, at: now) == [PlanLimit(.claude, isWeek: false, used: 17, resets: at(4, 15, 50)), PlanLimit(.claude, isWeek: true, used: 46, resets: at(6, 22))])
  #expect(PlanLimit.claude("Current session: 3% used", at: now) == [PlanLimit(.claude, isWeek: false, used: 3)])
  #expect(PlanLimit.claude("Sign in first").isEmpty)
  let answer = #"{"id":1,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":100,"windowDurationMins":10080,"resetsAt":1798329799},"secondary":null}}}"#
  #expect(PlanLimit.codex(Data(answer.utf8)) == [PlanLimit(.codex, isWeek: true, used: 100, resets: Date(timeIntervalSince1970: 1_798_329_799))])
  #expect(PlanLimit.codex(Data(answer.utf8))[0].left == 0 && PlanLimit.codex(Data(#"{"id":1,"error":{}}"#.utf8)).isEmpty)
}

@Test func busyAgentsAreSeen() {
  func claude(_ text: String) -> Bool? { Agents.claude(Data(text.utf8))?.isBusy }
  #expect(claude(#"{"pid":5,"sessionId":"a","status":"busy"}"#) == true)
  #expect(claude(#"{"pid":5,"sessionId":"a","status":"idle","promptedAt":1,"statusUpdatedAt":2}"#) == false)
  #expect(claude(#"{"pid":5,"sessionId":"a","status":"idle","promptedAt":3,"statusUpdatedAt":2}"#) == true)
  #expect(claude(#"{"pid":5,"status":"new word"}"#) == nil && Agents.claude(Data("{}".utf8)) == nil)
  func event(_ type: String) -> String { #"{"timestamp":"t","type":"event_msg","payload":{"type":""# + type + "\"}}\n" }
  #expect(Agents.codex(Data((event("task_started") + event("token_count")).utf8)) == true)
  #expect(Agents.codex(Data((event("task_started") + event("task_complete") + event("token_count")).utf8)) == false)
  #expect(Agents.codex(Data(event("token_count").utf8)) == nil && Agents.codex(Data(("cut off\"}\n" + event("turn_aborted")).utf8)) == false)
}

@Test func chatsAreReadLineByLine() {
  var chat = ChatRecord(.claude)
  for line in [
    #"{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"Fix the garden gate, please"},"cwd":"/Users/me/Garden","timestamp":"2026-05-04T10:00:00Z"}"#,
    #"{"isSidechain":false,"message":{"model":"claude-x","id":"m1","type":"message","role":"assistant","content":[{"type":"text","text":"The hinge is loose."}],"usage":{"input_tokens":10,"output_tokens":5}},"timestamp":"2026-05-04T10:00:01Z"}"#,
    #"{"isSidechain":false,"message":{"model":"claude-x","id":"m1","type":"message","role":"assistant","content":[{"type":"tool_use"}],"usage":{"input_tokens":10,"output_tokens":9}},"timestamp":"2026-05-04T10:00:02Z"}"#,
    #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"noise"}]}}"#,
    #"{"type":"user","message":{"role":"user","content":"<system-reminder>secret</system-reminder>"}}"#,
    #"{"type":"user","isSidechain":true,"message":{"role":"user","content":"Look for hinges"}}"#,
  ] { chat.read(Data(line.utf8)) }
  #expect(chat.title == "Fix the garden gate, please" && chat.folder == "/Users/me/Garden")
  #expect(chat.words == [.init(isMine: true, text: "Fix the garden gate, please"), .init(isMine: false, text: "The hinge is loose.")])
  #expect(chat.spent == ["2026-05-04 claude-x": 19])
  chat.read(Data(#"{"type":"custom-title","customTitle":"Garden gate"}"#.utf8))
  #expect(chat.title == "Garden gate" && chat.find(["garden"]) == "" && chat.find(["hinge", "loose"]) == "The hinge is loose." && chat.find(["fence"]) == nil)
  #expect(chat.gist == "Person: Fix the garden gate, please\n\nAssistant: The hinge is loose.")

  var codex = ChatRecord(.codex)
  for line in [
    #"{"timestamp":"2026-05-04T10:00:00Z","type":"session_meta","payload":{"id":"x","cwd":"/Users/me/Boat"}}"#,
    #"{"timestamp":"2026-05-04T10:00:00Z","type":"turn_context","payload":{"model":"gpt-x"}}"#,
    #"{"timestamp":"2026-05-04T10:00:00Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>x</environment_context>"}]}}"#,
    #"{"timestamp":"2026-05-04T10:00:00Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Paint the boat"}]}}"#,
    #"{"timestamp":"2026-05-04T10:00:00Z","type":"response_item","payload":{"type":"message","role":"developer","content":[{"type":"input_text","text":"Rules"}]}}"#,
    #"{"timestamp":"2026-05-04T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":100}}}}"#,
    #"{"timestamp":"2026-05-05T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":130}}}}"#,
  ] { codex.read(Data(line.utf8)) }
  #expect(codex.title == "Paint the boat" && codex.words.count == 1 && codex.folder == "/Users/me/Boat")
  #expect(codex.spent == ["2026-05-04 gpt-x": 100, "2026-05-05 gpt-x": 30])
  // It is kept in a file and read on later.
  let copy = try? JSONDecoder().decode(ChatRecord.self, from: JSONEncoder().encode(codex))
  #expect(copy == codex)
}

@Test func olderAppsStillUnderstandEachOther() throws {
  // A Mac or a phone from before leaves the new parts out.
  let old = #"{"version":1,"mac":"Mac","hosts":["10.0.0.2"],"port":47623,"displays":[]}"#
  let welcome = try JSONDecoder().decode(Welcome.self, from: Data(old.utf8))
  #expect(welcome.takesCare == nil && welcome.wakes == nil)
  let box = try JSONDecoder().decode(PasswordBox.self, from: Data(#"{"id":"6E0C5F0E-59C5-4C5E-9E0B-0B7E0C9C7A11","place":"x","isSafe":true}"#.utf8))
  #expect(box.unlocks == nil)
  let rule = AwakeRule(until: at(4, 10), whenDone: true, low: [.init(.codex, isWeek: false, left: 20)], thenSleep: true)
  for message in [PhoneMessage.awake(rule), .awake(nil), .care(true), .sleep, .lock, .flip("dark", true), .floors(saver: 40, floor: 10), .chats("gate"), .chat("x", summarized: true)] {
    #expect(try Packet(message).fromPhone == message)
  }
  var care = MacCare()
  (care.rule, care.limits, care.switches) = (rule, [PlanLimit(.claude, isWeek: true, used: 3)], [.init(id: "dark", title: "Dark", isOn: true)])
  #expect(try Packet(MacMessage.care(care)).fromMac == .care(care))
  #expect(MagicPacket.data(for: "a4:83:e7:01:02:ff")?.count == 102 && MagicPacket.data(for: "a4:83:e7:01:02") == nil && MagicPacket.data(for: "a4:83:e7:01:02:zz") == nil)
}
@Test func wakingLeavesNothingOpen() throws {
  /// The IPv4 sockets for single packets that this process has open.
  func open() -> Int {
    (Int32(0)..<2048).count { file in
      var (kind, size) = (Int32(0), socklen_t(MemoryLayout<Int32>.size))
      guard getsockopt(file, SOL_SOCKET, SO_TYPE, &kind, &size) == 0, kind == SOCK_DGRAM else { return false }
      var (place, length) = (sockaddr_storage(), socklen_t(MemoryLayout<sockaddr_storage>.size))
      let isThere = withUnsafeMutablePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(file, $0, &length) } }
      return isThere == 0 && place.ss_family == sa_family_t(AF_INET)
    }
  }
  // Something that listens on this Mac, at a port of its own.
  let ear = socket(AF_INET, SOCK_DGRAM, 0)
  defer { close(ear) }
  var (place, size) = (sockaddr_in(), socklen_t(MemoryLayout<sockaddr_in>.size))
  (place.sin_len, place.sin_family) = (UInt8(size), sa_family_t(AF_INET))
  inet_pton(AF_INET, "127.0.0.1", &place.sin_addr)
  let isBound = withUnsafeMutablePointer(to: &place) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(ear, $0, size) == 0 && getsockname(ear, $0, &size) == 0 }
  }
  try #require(isBound)
  var patience = timeval(tv_sec: 3, tv_usec: 0)
  setsockopt(ear, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
  let mac = "a4:83:e7:01:02:ff"
  MagicPacket.send(for: ["nonsense", mac], to: ["not an address", "", "127.0.0.1"], port: UInt16(bigEndian: place.sin_port))
  var bytes = [UInt8](repeating: 0, count: 200)
  let count = recv(ear, &bytes, bytes.count, 0)
  #expect(count == 102 && Data(bytes.prefix(102)) == MagicPacket.data(for: mac))
  // Nobody listens at this one, as on a Mac.
  for _ in 0..<300 { MagicPacket.send(for: [mac], to: ["127.0.0.1"], port: 9) }
  #expect(open() == 1)
}

@Test func aSwitchIsNothingToWatch() {
  // “Until you turn it off” only stays on. Everything else is something Swoop looks out for.
  #expect(!AwakeRule().hasEnd)
  #expect(!AwakeRule(thenSleep: true).hasEnd)
  #expect(AwakeRule(until: Date()).hasEnd)
  #expect(AwakeRule(whenDone: true).hasEnd)
  #expect(AwakeRule(low: [.init(.claude, isWeek: true, left: 10)]).hasEnd)
}
