import SwiftUI

struct SettingsView: View {
  @Bindable var mac: Mac
  @Environment(\.dismiss) private var dismiss
  @State private var isForgetting = false
  var body: some View {
    NavigationStack {
      SkyForm {
        Section {
          Toggle("Speak answers out loud", isOn: $mac.speaksAnswers)
          if mac.displays.count > 1 {
            Picker("Display", selection: $mac.display) {
              Text("The one in use").tag(UInt32?.none)
              ForEach(mac.displays) { Text($0.name).tag(Optional($0.id)) }
            }
          }
        } footer: {
          Text("When you talk to Swoop, it says its answer. While it listens, it says and does nothing until you press Send Now.").foregroundStyle(Color.onSky)
        }
        if mac.takesCare {
          Section {
            Toggle("Show names of chats", isOn: $mac.showsTitles)
          } footer: {
            Text("Turned off, a chat with Claude or Codex shows only who it is with, for when others can see this screen.").foregroundStyle(Color.onSky)
          }
        }
        Section { NavigationLink("Notifications, Live Activities and Widgets") { NoticesView(mac: mac) } }
        Section {
          if UIDevice.current.userInterfaceIdiom == .phone {
            Text("Action button: in the Settings app, open Action Button, swipe to Shortcut and choose Talk to Swoop.")
          }
          Text("Siri: say “Talk to Swoop”.")
        } header: {
          Text("Talk without looking for the app").foregroundStyle(Color.onSky)
        }
        Section {
          Text("On the same Wi-Fi this works by itself. Anywhere else, turn on Tailscale on your Mac and on this device, signed in to the same account.")
          Text("At home, Swoop wakes your Mac from sleep. Anywhere else, turn on Keep Awake before you leave. A Mac that is shut down has to be turned on by hand.")
        } header: {
          Text("Away from home").foregroundStyle(Color.onSky)
        }
        Section {
          Button("Forget This Mac", role: .destructive) { isForgetting = true }
        } footer: {
          Text("If you lose this device, forget it on your Mac: open Swoop there and go to Settings.").foregroundStyle(Color.onSky)
        }
      }
      .navigationTitle(mac.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton() } }
      .confirmationDialog("Forget \(mac.name)?", isPresented: $isForgetting, titleVisibility: .visible) {
        Button("Forget", role: .destructive) {
          dismiss()
          mac.forget()
        }
      }
    }
  }
}
