import SwiftUI

/// What the app is, how to get help, and the privacy policy, which is on the web so there is only one.
struct AboutView: View {
  private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

  var body: some View {
    List {
      Section {
        VStack(spacing: 10) {
          Mark(size: 72)
          Text("All the Timers").font(.title2.bold())
          Text("Version \(version)").foregroundStyle(.secondary)
          Text("Named timers for a whole household. They ring as real alarms, even on silent.").multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
      }
      .listRowBackground(Color.clear)
      Section {
        Link("Help", destination: Server.timers.appending(path: "about"))
        Link("Email us", destination: URL(string: "mailto:mattaniah@beezyworks.com?subject=All%20the%20Timers%20\(version)")!)
        Link("Privacy policy", destination: Server.timers.appending(path: "privacy"))
      } footer: {
        Text("Made by BeezyWorks.")
      }
    }
    .navigationTitle("About").navigationBarTitleDisplayMode(.inline)
  }
}
