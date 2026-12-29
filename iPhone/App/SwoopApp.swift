import AppIntents
import SwiftUI

@main
struct SwoopApp: App {
  private let mac = Mac.shared
  var body: some Scene {
    WindowGroup {
      RootView(mac: mac)
        .onOpenURL { mac.pair($0.absoluteString) }
        .tint(.swoop)
    }
  }
}

struct RootView: View {
  let mac: Mac
  @Environment(\.scenePhase) private var scenePhase
  @State private var showsExample = false
  var body: some View {
    ZStack {
      if mac.phase == .unpaired {
        PairView(notice: mac.notice, pair: mac.pair) {
          mac.showExample(true)
          showsExample = true
        }
        .sheet(isPresented: $showsExample) { mac.showExample(false) } content: { CareView(mac: mac) }
      } else {
        HomeView(mac: mac)
      }
    }
    #if DEBUG && targetEnvironment(simulator)
      .task {
        TestCall.turn()
        if let look = ProcessInfo.processInfo.environment["SWOOP_TEST_LOOK"] { mac.pretend(look) }
      }
    #endif
    .onChange(of: scenePhase, initial: true) {
      // Inactive is only a glance at notifications or a call coming in.
      if scenePhase != .inactive { mac.isOnScreen(scenePhase == .active) }
    }
  }
}

/// For the Action button, Siri and Shortcuts.
struct CallMac: AppIntent {
  static let title: LocalizedStringResource = "Call Mac"
  static let description = IntentDescription("Calls Swoop on your Mac, so you can tell it what to do.")
  static let supportedModes: IntentModes = .foreground
  @MainActor
  func perform() async throws -> some IntentResult {
    Mac.shared.startCall()
    return .result()
  }
}
struct SwoopShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: CallMac(), phrases: ["Call \(.applicationName)", "Call my Mac with \(.applicationName)"], shortTitle: "Call Mac",
      systemImageName: "phone.fill")
  }
}
