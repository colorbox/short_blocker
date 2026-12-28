import SwiftUI

/// プリセットの説明と登録（仕様書 9.4）。登録したルールは通常のルールとして編集できる。
struct PresetListView: View {
    @Environment(RuleStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        List {
            ForEach(Preset.all) { preset in
                Section(preset.title) {
                    Text(preset.summary)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("ブロックされる URL")
                            .font(.footnote.weight(.semibold))
                        ForEach(preset.blockedDescription, id: \.self) { line in
                            Text("・" + line).font(.footnote)
                        }
                    }

                    if !preset.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(preset.notes, id: \.self) { note in
                                Text("※ " + note)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if preset.isFullyAdded(in: store.configuration.rules) {
                        Label("追加済み", systemImage: "checkmark")
                            .foregroundStyle(.secondary)
                    } else {
                        Button("このプリセットを追加") {
                            attempt { try store.addPreset(preset) }
                        }
                    }

                    if let adapterID = preset.adapterID, let description = preset.adapterDescription {
                        Toggle(isOn: Binding(
                            get: { store.configuration.enabledAdapters.contains(adapterID) },
                            set: { value in attempt { try store.setAdapterEnabled(adapterID, value) } }
                        )) {
                            Text("誘導 UI を非表示")
                            Text(description)
                        }
                    }
                }
            }

            if let errorMessage {
                Section { ErrorText(errorMessage) }
            }
        }
        .navigationTitle("プリセット")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("閉じる") { dismiss() }
            }
        }
        .disabled(store.loadProblem != nil)
    }

    private func attempt(_ action: () throws -> Void) {
        do {
            try action()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
