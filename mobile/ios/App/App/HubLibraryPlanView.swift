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
            HubList {
                Section {
                    Text(plan.note).font(.body)
                } footer: {
                    Text("Nothing changes until you apply, and every change can be undone. After this first time, the library is kept in order by itself.").foregroundStyle(.secondary)
                }
                Section("Changes") {
                    ForEach(plan.changes.indices, id: \.self) { index in
                        Text(plan.changes[index]).font(.body)
                    }
                }
                if let error { Section { Text(error).foregroundStyle(HubTint.down) } }
            }
            .navigationTitle("Library Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { if !pushed { Button("Close") { dismiss() } } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Not Now") { notNow() }.disabled(busy)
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
