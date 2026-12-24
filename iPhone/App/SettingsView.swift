import SwiftUI

struct SettingsView: View {
  @Bindable var mac: Mac
  @Environment(\.dismiss) private var dismiss
  @State private var isForgetting = false
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Toggle("Speak answers on calls", isOn: $mac.speaksAnswers)
          Toggle("Show the Mac’s screen when I open Swoop", isOn: $mac.opensScreen)
          if mac.displays.count > 1 {
            Picker("Display", selection: $mac.display) {
              Text("The one in use").tag(UInt32?.none)
              ForEach(mac.displays) { Text($0.name).tag(Optional($0.id)) }
            }
          }
        }
        Section("Call without opening Swoop") {
          if UIDevice.current.userInterfaceIdiom == .phone {
            Text("Action button: in the Settings app, open Action Button, swipe to Shortcut and choose Call Mac.")
          }
          Text("Siri: say “Call Swoop”.")
        }
        Section("Away from home") {
          Text("On the same Wi-Fi this works by itself. Anywhere else, turn on Tailscale on your Mac and on this device, signed in to the same account.")
          Text("Your Mac has to be awake.")
        }
        Section {
          Button("Forget This Mac", role: .destructive) { isForgetting = true }
        } footer: {
          Text("If you lose this device, forget it on your Mac: open Swoop there and go to Settings.")
        }
      }
      .navigationTitle(mac.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
      .confirmationDialog("Forget \(mac.name)?", isPresented: $isForgetting, titleVisibility: .visible) {
        Button("Forget", role: .destructive) {
          dismiss()
          mac.forget()
        }
      }
    }
  }
}
