import AppKit
import Policy

/// All that Claude Code and Codex ever used here, what one chat cost, the exports from the web, and the Mac's apps, for
/// the phone. The script behind the usage page answers, so both say the same.
extension NoctalHost {
    /// What was added up more than a minute ago, if Swoop did that since it opened. Reading everything again can take a while.
    public var oldHistory: UsageHistory? { Collector.shared.old() }
    public func history() async -> UsageHistory { await Collector.shared.history() }
    public func cost(of chat: String) async -> ChatCost { await Collector.shared.cost(chat) }
    /// Where to open a chat from the web, which Swoop itself doesn't know.
    public nonisolated func link(toWebChat id: String) async -> URL? {
        guard ChatLink.isID(id), let chat = try? await ChatIndex().list().first(where: { $0.id == id }) else { return nil }
        return switch chat.agent {
        case .chatgpt: ChatLink.chatGPT(id)
        case .claudeWeb: ChatLink.claudeWeb(id)
        case .codex, .claude: nil
        }
    }
    /// The apps that could go on one of the two lists.
    public nonisolated func apps() async -> [NoctalSetup.App] {
        let me = Bundle.main.bundleIdentifier
        return await Task.detached(priority: .userInitiated) { InstalledApps.all().filter { $0.id != me } }.value
    }
}

/// Where a chat opens. Only an ID that looks like one becomes a part of a link.
public enum ChatLink {
    public static func isID(_ id: String) -> Bool { id.range(of: "^[a-zA-Z0-9-]{8,80}$", options: .regularExpression) != nil }
    public static func codex(_ id: String) -> URL? { isID(id) ? URL(string: "codex://threads/\(id)") : nil }
    static func chatGPT(_ id: String) -> URL? { isID(id) ? URL(string: "https://chatgpt.com/c/\(id)") : nil }
    static func claudeWeb(_ id: String) -> URL? { isID(id) ? URL(string: "https://claude.ai/chat/\(id)") : nil }
    /// Claude's app has no links to the chats of Claude Code.
    public static let claudeApp = "com.anthropic.claudefordesktop"
}

enum InstalledApps {
    /// Safari is in the last one. In Applications there is only a hidden link to it.
    static let folders = ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications", "/System/Cryptexes/App/System/Applications"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    /// The apps in these folders and in the folders right inside them, by name.
    static func all(in folders: [URL] = folders) -> [NoctalSetup.App] {
        var found = [String: NoctalSetup.App]()
        func look(_ folder: URL, deeper: Bool) {
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] {
                if file.pathExtension == "app" {
                    guard let id = Bundle(url: file)?.bundleIdentifier, found[id] == nil, !id.hasSuffix(".helper") else { continue }
                    let name = FileManager.default.displayName(atPath: file.path)
                    found[id] = .init(id: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
                } else if deeper, (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    look(file, deeper: false)
                }
            }
        }
        folders.forEach { look($0, deeper: true) }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Runs `collector.mjs`, each question only once at a time.
@MainActor
final class Collector {
    static let shared = Collector()
    typealias Run = @Sendable (_ arguments: [String]) async -> Data?
    private let run: Run
    private(set) var last: UsageHistory?
    private var reading: Task<UsageHistory, Never>?
    private var costs = [String: (cost: ChatCost, at: Date)]()
    init(_ run: @escaping Run = Collector.script) { self.run = run }

    private struct Trouble: Decodable { let error: String }
    private nonisolated static let silence = "Your Mac couldn’t read the usage. Try again."

    /// Two phones that ask at the same time wait for the same answer.
    func history(now: Date = Date()) async -> UsageHistory {
        if let last, now.timeIntervalSince(last.at) < 60 { return last }
        if let reading { return await reading.value }
        let task = Task { [run] in Self.history(await run(["report"])) }
        reading = task
        let new = await task.value
        reading = nil
        // One that didn't work doesn't take the place of one that did.
        if new.problem == nil { last = new }
        return new
    }
    func old(now: Date = Date()) -> UsageHistory? {
        guard var last, now.timeIntervalSince(last.at) >= 60 else { return nil }
        last.isOld = true
        return last
    }
    nonisolated static func history(_ data: Data?) -> UsageHistory {
        var none = UsageHistory()
        guard let data else {
            none.problem = "Your Mac needs Node.js to read the usage."
            return none
        }
        if let history = try? JSONDecoder().decode(UsageHistory.self, from: data) { return history }
        none.problem = (try? JSONDecoder().decode(Trouble.self, from: data))?.error ?? silence
        return none
    }

    func cost(_ chat: String, now: Date = Date()) async -> ChatCost {
        guard chat.range(of: "^[a-fA-F0-9-]{20,50}$", options: .regularExpression) != nil else { return ChatCost(id: chat, problem: "That isn’t a chat with Codex.") }
        if let known = costs[chat], now.timeIntervalSince(known.at) < 60 { return known.cost }
        let new = Self.cost(chat, await run(["detail", chat]))
        if new.problem == nil { costs[chat] = (new, now) }
        return new
    }
    nonisolated static func cost(_ chat: String, _ data: Data?) -> ChatCost {
        struct Answer: Decodable {
            struct Usage: Decodable {
                struct Thread: Decodable { let nativeUsageUsdMicros, estimatedUsageUsdMicros, estimatedUsageCreditsMicros: Double? }
                let threadUsage: Thread?
                let error: String?
            }
            let usage: Usage?
            let error: String?
        }
        guard let data, let answer = try? JSONDecoder().decode(Answer.self, from: data), answer.error == nil, answer.usage?.error == nil else {
            return ChatCost(id: chat, problem: "OpenAI didn’t say what this chat cost. Try again later.")
        }
        func whole(_ micros: Double?) -> Double? { micros.map { $0 / 1_000_000 } }
        let thread = answer.usage?.threadUsage
        return ChatCost(id: chat, billed: whole(thread?.nativeUsageUsdMicros), estimated: whole(thread?.estimatedUsageUsdMicros), credits: whole(thread?.estimatedUsageCreditsMicros))
    }

    /// Reads the chats of an export into Noctal's own list.
    func take(_ file: URL, _ plan: AwakeRule.Plan) async -> (chats: Int?, problem: String?) {
        struct Answer: Decodable {
            let count: Int?
            let error: String?
        }
        guard let data = await run([plan == .codex ? "import-chatgpt" : "import-claude", file.path]) else { return (nil, "Your Mac needs Node.js to read an export.") }
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        if let count = answer?.count { return (count, nil) }
        return (nil, answer?.error ?? "Your Mac couldn’t read this export.")
    }

    /// Nil when there is nothing that could run it.
    private nonisolated static func script(_ arguments: [String]) async -> Data? {
        guard let node = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].first(where: FileManager.default.isExecutableFile), let script = Assets.file("collector.mjs") else { return nil }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: node)
                process.arguments = ["--disable-warning=ExperimentalWarning", script.path] + arguments
                (process.standardOutput, process.standardError, process.standardInput) = (pipe, FileHandle.nullDevice, FileHandle.nullDevice)
                // The same days as on the usage page.
                process.environment = ProcessInfo.processInfo.environment.merging(["TZ": "America/New_York"]) { $1 }
                do { try process.run() } catch { return done.resume(returning: Data()) }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                done.resume(returning: data)
            }
        }
    }
}

/// An export from ChatGPT or Claude that comes from a phone in parts. Until it was read it is in a folder that only this
/// person can open, and then it is gone.
@MainActor
public final class ExportBox {
    typealias Read = @MainActor (URL, AwakeRule.Plan) async -> (chats: Int?, problem: String?)
    private struct Coming {
        let first: ExportPart
        let folder: URL, file: URL
        let handle: FileHandle
        var got = 0
    }
    private var coming: Coming?
    private var isReading = false
    private let read: Read
    private let parent: URL
    public convenience init() { self.init(in: FileManager.default.temporaryDirectory) { await Collector.shared.take($0, $1) } }
    init(in parent: URL, read: @escaping Read) { (self.parent, self.read) = (parent, read) }

    public func take(_ part: ExportPart) async -> ExportState {
        func no(_ why: String) -> ExportState {
            if !isReading { drop() }
            return ExportState(id: part.id, got: 0, problem: why)
        }
        guard !isReading else { return no("Your Mac is still reading the last export.") }
        if part.start == 0 {
            drop()
            guard part.size > 0, part.size <= ExportPart.limit else { return no("This file is too large to send from here.") }
            let free = (try? parent.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
            // The script unpacks it too.
            guard free > Int64(part.size) * 2 + 1_000_000_000 else { return no("Your Mac doesn’t have enough free space for this export.") }
            do { coming = try begin(part) } catch { return no("Your Mac couldn’t save the export.") }
        }
        guard var now = coming, now.first.id == part.id, now.got == part.start, now.first.size == part.size, !part.data.isEmpty, part.start + part.data.count <= part.size else {
            return no("The export didn’t arrive in one piece. Try again.")
        }
        do { try now.handle.write(contentsOf: part.data) } catch { return no("Your Mac couldn’t save the export.") }
        now.got += part.data.count
        coming = now
        guard now.got == part.size else { return ExportState(id: part.id, got: now.got) }
        try? now.handle.close()
        isReading = true
        let (chats, problem) = await read(now.file, now.first.plan)
        isReading = false
        drop()
        return ExportState(id: part.id, got: now.got, chats: chats, problem: problem)
    }
    /// The phone is gone or wants something else. What is being read still gets through, and goes away after that.
    public func drop() {
        guard !isReading, let old = coming else { return }
        coming = nil
        try? old.handle.close()
        try? FileManager.default.removeItem(at: old.folder)
    }
    private func begin(_ part: ExportPart) throws -> Coming {
        let folder = parent.appendingPathComponent("swoop-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent(part.isZip ? "export.zip" : "conversations.json")
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        return Coming(first: part, folder: folder, file: file, handle: try FileHandle(forWritingTo: file))
    }
}
