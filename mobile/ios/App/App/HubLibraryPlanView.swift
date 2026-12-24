import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

/// Knowledge AI's plan for the whole library, in plain sentences, with the
/// choice to apply it. Approving also lets later reviews apply directly.
struct HubLibraryPlanView: View {
    let plan: HubHomeKnowledge.Library.Plan
    let busy: Bool
    let error: String?
    var pushed = false
    let apply: () -> Void
    let notNow: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HubNavigation(pushed: pushed) {
            List {
                Section {
                    Text(plan.note).font(.body)
                } header: { Text("Knowledge AI") } footer: {
                    Text("Nothing changes until you apply. Every change is saved in the domain history and can be undone. After you approve this once, Knowledge AI keeps the library in order by itself.").foregroundStyle(.secondary)
                }
                Section("Changes") {
                    ForEach(plan.changes.indices, id: \.self) { index in
                        Text(plan.changes[index]).font(.subheadline)
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Library Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { if !pushed { Button("Close") { dismiss() } } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Not Now", role: .destructive) { notNow() }.disabled(busy)
                    Spacer()
                    Button { apply() } label: {
                        if busy { ProgressView() } else { Text("Apply Plan").font(.body.weight(.semibold)) }
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("hub.knowledge.libraryPlan.apply")
                }
            }
        }
    }
}
