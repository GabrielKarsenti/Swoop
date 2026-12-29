import AppIntents
import SwiftUI

@main
struct SwoopApp: App {
  @UIApplicationDelegateAdaptor private var delegate: AppDelegate
  private let mac = Mac.shared
  var body: some Scene {
    WindowGroup {
      RootView(mac: mac)
        .onOpenURL { link in
          if let place = Place(link: link) { mac.goes = place } else { mac.pair(link.absoluteString) }
        }
        .tint(.swoop)
    }
    .backgroundTask(.appRefresh(Refresh.id)) { await Refresh.run() }
  }
}

struct RootView: View {
  let mac: Mac
  @Environment(\.scenePhase) private var scenePhase
  @State private var showsExample = false
  var body: some View {
    ZStack {
      #if DEBUG && targetEnvironment(simulator)
        if let look = ProcessInfo.processInfo.environment["SWOOP_TEST_LOOK"], ["widgets", "cards"].contains(look) { Gallery(look: look).zIndex(1).background(Sky()) }
      #endif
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
        TestTalk.turn()
        if let look = ProcessInfo.processInfo.environment["SWOOP_TEST_LOOK"] { mac.pretend(look) }
        await TestTalk.press(mac)
      }
    #endif
    .onChange(of: scenePhase, initial: true) {
      // iOS lets an app start a Live Activity only until it is in the background.
      if scenePhase == .inactive { mac.isLeaving() }
      // Inactive is only a glance at notifications or a call coming in.
      if scenePhase != .inactive { mac.isOnScreen(scenePhase == .active) }
    }
  }
}

struct SwoopShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: CallMac(), phrases: ["Talk to \(.applicationName)", "Call \(.applicationName)", "Call my Mac with \(.applicationName)"],
      shortTitle: "Talk to Swoop", systemImageName: "mic.fill")
    AppShortcut(intent: AskSwoop(), phrases: ["Ask \(.applicationName)"], shortTitle: "Ask Swoop", systemImageName: "paperplane.fill")
    AppShortcut(
      intent: SetNoctal(), phrases: ["Set Noctal with \(.applicationName)", "Keep my Mac awake with \(.applicationName)"], shortTitle: "Set Noctal",
      systemImageName: "moon.fill")
  }
}
