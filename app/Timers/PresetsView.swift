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
