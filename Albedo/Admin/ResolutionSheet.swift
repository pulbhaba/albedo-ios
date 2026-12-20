import AlbedoKit
import SwiftUI

/// Approve or reject with an optional reason the requester sees.
struct ResolutionSheet: View {
    let resolution: Resolution
    let model: WriterRequestsModel
    @FocusState private var focused: Bool

    private var username: String { resolution.request.username }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: resolution.approve
                        ? String(localized: """
                            They get the writer role and keep their other roles. \
                            It applies at their next sign-in or session refresh.
                            """)
                        : String(localized: """
                            Their roles stay as they are. They can see the reason on their Become a writer page.
                            """))
                        .font(.subheadline)
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                Section {
                    TextField(
                        text: Binding { model.state.resolving?.reason ?? "" } set: { model.editReason($0) },
                        axis: .vertical
                    ) {
                        Text("Reason (optional)")
                    }
                    .lineLimit(3...8)
                    .focused($focused)
                    .accessibilityIdentifier("admin.resolution.reason")
                } header: {
                    Text("Reason (optional)")
                } footer: {
                    reasonFooter
                }
            }
            .navigationTitle(Text(verbatim: title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancelResolution() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(resolution.approve ? String(localized: "Approve") : String(localized: "Reject")) {
                        model.submitResolution()
                    }
                    .disabled(resolution.reasonTooLong)
                    .accessibilityIdentifier("admin.resolution.submit")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var title: String {
        resolution.approve
            ? String(localized: "Approve \(username) as a writer?")
            : String(localized: "Reject the request from \(username)?")
    }

    @ViewBuilder private var reasonFooter: some View {
        let length = AdminRules.length(AdminRules.trimmed(resolution.reason))
        let limit = AdminRules.maxResolutionReason
        if resolution.reasonTooLong {
            Text(verbatim: String(localized: "Keep the reason to \(limit) characters or fewer."))
                .foregroundStyle(Color.Theme.error)
        } else {
            Text(verbatim: "\(length.formatted()) / \(limit.formatted())")
                .accessibilityLabel(Text(verbatim: String(localized: "\(length) of \(limit) characters")))
        }
    }
}
