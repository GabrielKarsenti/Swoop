import SwiftUI

struct SettingsView: View {
  @Bindable var mac: Mac
  @Environment(\.dismiss) private var dismiss
  @State private var isForgetting = false
  var body: some View {
    NavigationStack {
      SkyForm {
        Section {
          Toggle("Send when I finish talking", isOn: $mac.sendsItself)
          Toggle("Speak answers on calls", isOn: $mac.speaksAnswers)
          if mac.displays.count > 1 {
            Picker("Display", selection: $mac.display) {
              Text("The one in use").tag(UInt32?.none)
              ForEach(mac.displays) { Text($0.name).tag(Optional($0.id)) }
            }
          }
        } footer: {
          Text("On a call, Swoop waits while you think and sends when you’re done. Turn this off to tap to talk and tap to send.").foregroundStyle(Color.onSky)
        }
        if mac.takesCare {
          Section {
            Toggle("Show names of chats", isOn: $mac.showsTitles)
          } footer: {
            Text("Turned off, a chat with Claude or Codex shows only who it is with, for when others can see this screen.").foregroundStyle(Color.onSky)
          }
        }
        Section {
          if UIDevice.current.userInterfaceIdiom == .phone {
            Text("Action button: in the Settings app, open Action Button, swipe to Shortcut and choose Call Mac.")
          }
          Text("Siri: say “Call Swoop”.")
        } header: {
          Text("Call without opening Swoop").foregroundStyle(Color.onSky)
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
