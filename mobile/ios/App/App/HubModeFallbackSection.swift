import SwiftUI
import HubNative

/// The model that takes over when a mode's own one does not answer.
struct HubModeFallbackSection: View {
    let catalog: HubModelCatalog
    /// The ids of the two models, as in the catalogue.
    let first: String
    @Binding var second: String

    var body: some View {
        Section {
            NavigationLink {
                HubCatalogModelPicker(catalog: catalog, selection: $second, title: "Fallback model", emptyLabel: "No fallback model")
            } label: {
                HStack {
                    Text("Fallback model")
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(name).lineLimit(1)
                        if let provider { Text(provider).font(.caption).lineLimit(1) }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("hub.mode.fallback")
        } footer: {
            Text(hint).foregroundStyle(.secondary)
        }
    }

    private var chosen: HubModelCatalog.Model? { catalog.models.first { $0.id == second } }

    private var name: String {
        if second.isEmpty { return String(localized: "None") }
        return chosen?.name ?? second
    }

    private var provider: String? {
        chosen.map { model in catalog.providers.first { $0.id == model.provider }?.name ?? model.provider }
    }

    private var hint: String {
        if !second.isEmpty, second == first { return String(localized: "This is the same model. Choose another one, or it can't help.") }
        if let chosen, let own = catalog.models.first(where: { $0.id == first }), own.provider == chosen.provider, let provider {
            return String(localized: "Both models are from \(provider). When its limit is used up, neither answers. A model from another provider still would.")
        }
        return String(localized: "Takes over when the model above can't be reached or has used up its limit. The chat shows when that happens.")
    }
}
