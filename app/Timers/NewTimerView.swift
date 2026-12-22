import SwiftUI

struct NewTimerView: View {
  @Environment(TimerStore.self) private var store
  @Environment(\.dismiss) private var dismiss
  @AppStorage("lastLength") private var seconds = 300
  @State private var name = ""
  @State private var shared = false
  @State private var people: Set<String> = []
  @State private var keep = false

  var body: some View {
    NavigationStack {
      Form {
        Section { LengthWheel(seconds: $seconds) }.listRowBackground(Color.clear).listRowInsets(.init())
        Section {
          TextField("Name", text: $name).submitLabel(.done).onChange(of: name) { if name.count > 80 { name = String(name.prefix(80)) } }
          if !trimmed.isEmpty { Toggle("Save as a preset", isOn: $keep) }
        }
        if !store.others.isEmpty {
          Section {
            ForEach(store.others) { person in
              Toggle(isOn: Binding { people.contains(person.id) } set: { if $0 { people.insert(person.id) } else { people.remove(person.id) } }) {
                HStack(spacing: 12) {
                  Seat(name: person.name, state: people.contains(person.id) ? .set : .out, size: 32)
                  Text("Ring for \(person.name)")
                }
              }
            }
            Toggle("Show to the household", isOn: $shared)
          } footer: {
            Text(shared ? "Everyone at home can see it. It only rings for you and the people you pick." : "Private: only the people it rings for can see it.")
          }
        }
      }
      .tint(.flame)
      .listSectionSpacing(.compact).contentMargins(.top, 0, for: .scrollContent)
      .animation(.default, value: trimmed.isEmpty)
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("New timer").navigationBarTitleDisplayMode(.inline)
      .toolbar { CloseButton { dismiss() } }
      .safeAreaBar(edge: .bottom) {
        Button("Start", action: start).buttonStyle(WideButton.main).disabled(seconds == 0).padding(.horizontal, 20).padding(.vertical, 8)
      }
    }
    .onAppear { shared = store.settings.sharedByDefault }
    .showsProblems(store)
  }

  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func start() {
    guard store.start(label: trimmed, seconds: Double(seconds), shared: shared, people: Array(people)) != nil else { return }
    if keep, !trimmed.isEmpty {
      var settings = store.settings
      settings.presets.append(.init(label: trimmed, total: Double(seconds) * 1000))
      store.save(settings)
    }
    dismiss()
  }
}

/// Hours, minutes and seconds, as in Clock.
struct LengthWheel: View {
  @Binding var seconds: Int

  var body: some View {
    HStack(spacing: 0) {
      wheel("hr", "hours", 24, 3600)
      wheel("min", "minutes", 60, 60)
      wheel("sec", "seconds", 60, 1)
    }
    .frame(height: 200)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
  }

  private func wheel(_ unit: String, _ name: String, _ count: Int, _ size: Int) -> some View {
    let value = Binding { seconds / size % count } set: { seconds += ($0 - seconds / size % count) * size }
    return Picker(name, selection: value) {
      ForEach(0..<count, id: \.self) { n in
        Text("\(n) \(Text(unit).font(.callout).foregroundStyle(.secondary))").monospacedDigit().tag(n).accessibilityLabel("\(n) \(name)")
      }
    }
    .pickerStyle(.wheel).labelsHidden()
  }
}
