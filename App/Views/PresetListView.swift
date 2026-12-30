import SwiftUI

/// ワンタップで追加できるサイトの説明と登録（仕様書 9.4）。登録したルールは通常のルールとして編集できる。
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
                        Text("ブロックされるページ")
                            .font(.footnote.weight(.semibold))
                        ForEach(preset.blockedDescription, id: \.self) { line in
                            Text(verbatim: "• " + line).font(.footnote)
                        }
                    }

                    if !preset.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(preset.notes, id: \.self) { note in
                                Text("※ \(note)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if preset.isFullyAdded(in: store.configuration.rules) {
                        Label("追加済み", systemImage: "checkmark")
                            .foregroundStyle(.secondary)
                    } else {
                        Button("「\(preset.title)」をブロックする") {
                            attempt { try store.addPreset(preset) }
                        }
                        .accessibilityIdentifier("preset.add.\(preset.id)")
                    }

                    // ルールを追加していないサイトで入口だけ隠しても意味がないので、追加後にだけ出す。
                    if preset.isFullyAdded(in: store.configuration.rules),
                       let adapterID = preset.adapterID, let description = preset.adapterDescription {
                        Toggle(isOn: Binding(
                            get: { store.configuration.enabledAdapters.contains(adapterID) },
                            set: { value in attempt { try store.setAdapterEnabled(adapterID, value) } }
                        )) {
                            Text("ショートへの入口を隠す")
                            Text(description)
                        }
                    }
                }
            }

            if let errorMessage {
                Section { ErrorText(errorMessage) }
            }
        }
        .navigationTitle("ブロックできるサイト")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("閉じる") { dismiss() }
                    .accessibilityIdentifier("presets.close")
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
