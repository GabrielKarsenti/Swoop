import Foundation

/// Sleep has one switch on this Mac, and two things in Swoop use it: a session, and a phone that is looking at the Mac.
/// Each says what it wants here, one after the other, and sleep comes back once neither wants it off.
final class SharedSleepGuard: SleepGuarding, @unchecked Sendable {
    private let inner: any SleepGuarding
    private let lock = NSLock()
    private var last: Task<Void, any Error>?
    private var held = false
    /// What the session asked for last. Nil until it did.
    private var wanted: Bool?

    init(_ inner: any SleepGuarding) { self.inner = inner }

    func setSleepDisabled(_ disabled: Bool) async throws {
        try await inTurn { () -> Bool? in
            self.wanted = disabled
            return self.held && !disabled ? nil : disabled
        }
    }

    /// The engine takes a switch that is still on without a session as something to undo. What a phone holds isn't.
    func isSleepDisabled() async throws -> Bool {
        let isOff = try await inner.isSleepDisabled()
        return lock.withLock { isOff && (wanted == true || !held) }
    }

    /// While a phone looks at the Mac.
    func hold(_ on: Bool) async throws {
        try await inTurn { () -> Bool? in
            self.held = on
            return !on && self.wanted == true ? nil : on
        }
    }

    /// `change` runs under the lock once it is its turn, and says what the switch has to be, or nil to leave it.
    private func inTurn(_ change: @escaping @Sendable () -> Bool?) async throws {
        let turn = lock.withLock { () -> Task<Void, any Error> in
            let before = last
            let turn = Task { [inner, lock] in
                _ = await before?.result
                if let new = lock.withLock(change) { try await inner.setSleepDisabled(new) }
            }
            last = turn
            return turn
        }
        try await withTaskCancellationHandler { try await turn.value } onCancel: { turn.cancel() }
    }

    func setLowPowerMode(_ on: Bool) async throws { try await inner.setLowPowerMode(on) }
    func isLowPowerModeOn() async throws -> Bool { try await inner.isLowPowerModeOn() }
}

/// Keeps the Mac awake while a phone looks at it. It isn't a session: it has no rule, touches nothing else and doesn't
/// light up the moon.
@MainActor
final class PhoneHold {
    private let sleep: SharedSleepGuard
    private var activity: NSObjectProtocol?
    private var keeper: Process?
    private var line: FileHandle?
    private(set) var isOn = false

    init(_ sleep: SharedSleepGuard) { self.sleep = sleep }

    /// Reading fails once Swoop is gone, also when it crashed, because nobody holds the other end any more.
    /// A session that is still written down is Swoop's next start's to look after, and the backstop's.
    private static let script = """
        trap '' TERM HUP INT
        while read -r _; do :; done
        [ -f "$HOME/Library/Application Support/Insomnia/session.json" ] && exit
        sudo -n /usr/bin/pmset -a disablesleep 0
        """

    func set(_ on: Bool) async {
        guard on != isOn else { return }
        isOn = on
        if on {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "A phone uses this Mac")
            watch()
        } else if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        do {
            try await sleep.hold(on)
            if !isOn { dismiss() }
        } catch {
            // If it was to give sleep back, the watcher does that once Swoop is gone.
            Log.error("could not \(on ? "keep the Mac awake for" : "give sleep back after") a phone: \(error.localizedDescription)")
        }
    }

    #if LAB
        // It would change the real Mac.
        private func watch() {}
    #else
        private func watch() {
            guard keeper?.isRunning != true else { return }
            let (child, pipe) = (Process(), Pipe())
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", Self.script]
            child.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            child.standardInput = pipe
            (child.standardOutput, child.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            // Another tool that Swoop starts must not hold it open.
            _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
            guard (try? child.run()) != nil else { return }
            (keeper, line) = (child, pipe.fileHandleForWriting)
        }
    #endif
    private func dismiss() {
        if let keeper, keeper.isRunning {
            kill(keeper.processIdentifier, SIGKILL)
            keeper.waitUntilExit()
        }
        try? line?.close()
        (keeper, line) = (nil, nil)
    }
}
