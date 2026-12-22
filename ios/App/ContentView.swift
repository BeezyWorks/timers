import SwiftUI

struct ContentView: View {
  @AppStorage("person") private var person = ""
  @AppStorage("pushError") private var pushError = ""
  @State private var draftName = ""
  @State private var state: ServerState?
  @State private var message = ""
  @State private var permissions = ""
  @State private var backup = false

  var body: some View {
    NavigationStack {
      List {
        if person.isEmpty { nameSection } else { testSections }
      }
      .navigationTitle("Timers Test")
      .refreshable { await refresh() }
      .task(id: person) {
        guard !person.isEmpty else { return }
        permissions = await Setup.permissions()
        await Setup.register()
        while !Task.isCancelled {
          await refresh()
          try? await Task.sleep(for: .seconds(5))
        }
      }
    }
  }

  private var nameSection: some View {
    Section("Whose phone is this?") {
      TextField("Name", text: $draftName)
      Button("Continue") { person = draftName.trimmingCharacters(in: .whitespaces) }
        .disabled(draftName.trimmingCharacters(in: .whitespaces).isEmpty)
    }
  }

  @ViewBuilder private var testSections: some View {
    Section {
      if !permissions.isEmpty { Text(permissions) }
      if !pushError.isEmpty { Text(pushError).foregroundStyle(.red) }
      if state?.pushReady == false { Text("The Worker has no push key yet").foregroundStyle(.red) }
      if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
    }
    Section("1. Siri") {
      Text("Say “Hey Siri, set a 5 minute timer”, then see whether it shows up below or in Clock.")
    }
    Section("2. Rings on time") {
      Button("One-minute timer here") { run { try await Timers.start(label: "One minute", seconds: 60, from: "app") } }
      Button("Start 20 timers over 5½ hours") {
        run {
          for m in Timers.reliabilityMinutes {
            try await Timers.start(label: "\(Int(m)) min", seconds: m * 60, from: "app")
          }
        }
      }
      Text("Lock the phone and tap Stop as soon as each one rings.").font(.footnote)
    }
    Section("3. Set it on another phone") {
      Toggle("Also push when it ends", isOn: $backup)
      ForEach(others) { d in
        Button("Two-minute timer on \(d.name)\(d.canPush ? "" : " (no push token)")") {
          run {
            try await Timers.start(
              label: "From \(person)", seconds: 120, from: "app", on: [d.id, API.deviceID], backup: backup)
          }
        }
      }
      if others.isEmpty { Text("Open the app on a second phone first").foregroundStyle(.secondary) }
    }
    Section("4. Stop it everywhere") {
      ForEach(live) { t in
        HStack {
          Text(t.label)
          Spacer()
          Text(t.ends, style: .relative).monospacedDigit().foregroundStyle(.secondary)
          Button("Stop") {
            run {
              if let id = UUID(uuidString: t.id) { _ = try? TimerAlarm.stop(id: id) }
              try await API.call("cancel", ["id": t.id, "deviceId": API.deviceID])
            }
          }.buttonStyle(.bordered)
        }
      }
      if live.isEmpty { Text("No timers").foregroundStyle(.secondary) }
    }
    Section("Log") {
      ForEach(state?.events.prefix(60) ?? []) { e in
        VStack(alignment: .leading) {
          Text("\(e.kind) · \(e.label ?? "")\(late(e))")
          Text("\(e.device ?? "Worker") · \(e.detail ?? "")").font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }

  private var others: [ServerState.Device] { state?.devices.filter { $0.id != API.deviceID } ?? [] }
  /// Ringing ones stay listed for ten minutes, so there is time to stop them from here.
  private var live: [ServerState.Timer] {
    state?.timers.filter { $0.state != "cancelled" && $0.ends.timeIntervalSinceNow > -600 } ?? []
  }

  private func late(_ e: ServerState.Event) -> String {
    guard e.kind == "dismissed", let late = e.late else { return "" }
    return " · \(Int(late))s after it ended"
  }

  private func run(_ work: @escaping () async throws -> some Any) {
    Task {
      do {
        _ = try await work()
        message = ""
      } catch { message = error.localizedDescription }
      await refresh()
    }
  }

  private func refresh() async {
    do { state = try await API.call("state") } catch is CancellationError {} catch {
      message = "Can’t reach the Worker: \(error.localizedDescription)"
    }
  }
}
