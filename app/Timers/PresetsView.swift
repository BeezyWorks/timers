import SwiftUI

/// The one-tap timers: add, change, reorder, delete.
struct PresetsView: View {
  @Environment(TimerStore.self) private var store
  @State private var editing: TimerStore.Preset?

  var body: some View {
    List {
      ForEach(store.settings.presets) { p in
        Button { editing = p } label: {
          LabeledContent { Text(Length.short(p.total / 1000)) } label: { Text(p.label).foregroundStyle(Color.primary) }.contentShape(.rect)
        }
        .accessibilityHint("Changes it")
      }
      .onDelete { gone in change { $0.remove(atOffsets: gone) } }
      .onMove { from, to in change { $0.move(fromOffsets: from, toOffset: to) } }
      Button("Add a preset", systemImage: "plus") { editing = .init(label: "", total: 10 * 60_000) }
      Section {
        NavigationLink { PomodoroEditor(rounds: store.settings.pomodoro) } label: {
          LabeledContent("Pomodoro", value: store.settings.pomodoro.lengths)
        }
      }
    }
    .navigationTitle("Presets").navigationBarTitleDisplayMode(.inline)
    .toolbar { EditButton() }
    .sheet(item: $editing) { preset in
      PresetEditor(preset: preset, isNew: !store.settings.presets.contains { $0.id == preset.id }) { new in
        change { list in
          if let i = list.firstIndex(where: { $0.id == new.id }) { list[i] = new } else { list.append(new) }
        }
      } delete: {
        change { $0.removeAll { $0.id == preset.id } }
      }
      .tint(.ember)
    }
  }

  private func change(_ work: (inout [TimerStore.Preset]) -> Void) {
    var settings = store.settings
    work(&settings.presets)
    store.save(settings)
  }
}

extension Pomodoro {
  /// 25/5 min
  var lengths: String { "\(Int(focus / 60_000))/\(Int(short / 60_000)) min" }
}

/// How long a new Pomodoro's rounds are. One that is running keeps its own.
private struct PomodoroEditor: View {
  @Environment(TimerStore.self) private var store
  @State var rounds: Pomodoro

  var body: some View {
    Form {
      Section {
        minutes("Focus", $rounds.focus, 5...120, by: 5)
        minutes("Break", $rounds.short, 1...30, by: 1)
        minutes("Long break", $rounds.long, 5...60, by: 5)
        Stepper(value: $rounds.rounds, in: 2...8) { LabeledContent("Rounds", value: "\(rounds.rounds)") }
      } footer: {
        Text("Focus, then a break. After \(rounds.rounds) rounds the break is a long one. Each round waits for you to start it.")
      }
    }
    .navigationTitle("Pomodoro").navigationBarTitleDisplayMode(.inline)
    .onDisappear {
      guard rounds != store.settings.pomodoro else { return }
      var settings = store.settings
      settings.pomodoro = rounds
      store.save(settings)
    }
  }

  private func minutes(_ name: String, _ length: Binding<Double>, _ range: ClosedRange<Int>, by step: Int) -> some View {
    let value = Binding { Int(length.wrappedValue / 60_000) } set: { length.wrappedValue = Double($0) * 60_000 }
    return Stepper(value: value, in: range, step: step) { LabeledContent(name, value: Length.short(length.wrappedValue / 1000)) }
  }
}

private struct PresetEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State var preset: TimerStore.Preset
  var isNew: Bool
  var save: (TimerStore.Preset) -> Void
  var delete: () -> Void

  private var name: String { String(preset.label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }

  var body: some View {
    NavigationStack {
      Form {
        Section { LengthWheel(seconds: Binding { Int(preset.total / 1000) } set: { preset.total = Double($0) * 1000 }) }
          .listRowBackground(Color.clear).listRowInsets(.init())
        Section { TextField("Name", text: $preset.label) }
        if !isNew {
          Button("Delete preset", role: .destructive) {
            delete()
            dismiss()
          }
        }
      }
      .contentMargins(.top, 0, for: .scrollContent)
      .navigationTitle(isNew ? "New preset" : "Change preset").navigationBarTitleDisplayMode(.inline)
      .toolbar { CloseButton { dismiss() } }
      .safeAreaBar(edge: .bottom) {
        Button("Save") {
          preset.label = name
          save(preset)
          dismiss()
        }
        .buttonStyle(WideButton.main).disabled(name.isEmpty || preset.total < 1000).padding(.horizontal, 20).padding(.vertical, 8)
      }
    }
  }
}
