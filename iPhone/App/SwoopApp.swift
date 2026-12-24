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

extension Color {
  /// Swoop's blue, lighter in the dark.
  static let swoop = Color(
    UIColor {
      $0.userInterfaceStyle == .dark ? UIColor(red: 0.29, green: 0.65, blue: 0.98, alpha: 1) : UIColor(red: 0.08, green: 0.45, blue: 0.9, alpha: 1)
    })
}

struct RootView: View {
  let mac: Mac
  @Environment(\.scenePhase) private var scenePhase
  var body: some View {
    ZStack {
      if mac.phase == .unpaired {
        PairView(notice: mac.notice, pair: mac.pair)
      } else {
        HomeView(mac: mac)
      }
    }
    #if DEBUG && targetEnvironment(simulator)
      .task { TestCall.turn() }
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
