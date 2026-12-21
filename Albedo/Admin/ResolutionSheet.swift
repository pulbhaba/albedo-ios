import AlbedoKit
import SwiftUI

/// Approve or reject with an optional reason the requester sees.
struct ResolutionSheet: View {
    let resolution: Resolution
    let model: WriterRequestsModel

    private var username: String { resolution.request.username }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: title)
                        .appFont(.headline)
                        .foregroundStyle(Color.Theme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: resolution.approve
                        ? String(localized: """
                            They get the writer role and keep their other roles. \
                            It applies at their next sign-in or session refresh.
                            """)
                        : String(localized: """
                            Their roles stay as they are. They can see the reason on their Become a writer page.
                            """))
                        .appFont(.subheadline)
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
                    .accessibilityIdentifier("admin.resolution.reason")
                } header: {
                    Text("Reason (optional)").appFont(.footnote)
                } footer: {
                    reasonFooter.appFont(.footnote)
                }
            }
            .navigationTitle(Text(verbatim: actionLabel))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancelResolution() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(actionLabel) {
                        model.submitResolution()
                    }
                    .disabled(resolution.reasonTooLong)
                    .accessibilityIdentifier("admin.resolution.submit")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var actionLabel: String {
        resolution.approve ? String(localized: "Approve") : String(localized: "Reject")
    }

    private var title: String {
        resolution.approve
            ? String(localized: "Approve \(username) as a writer?", locale: .app)
            : String(localized: "Reject the request from \(username)?", locale: .app)
    }

    @ViewBuilder private var reasonFooter: some View {
        let length = AdminRules.length(AdminRules.trimmed(resolution.reason))
        let limit = AdminRules.maxResolutionReason
        if resolution.reasonTooLong {
            Text(verbatim: String(localized: "Keep the reason to \(limit) characters or fewer.", locale: .app))
                .foregroundStyle(Color.Theme.error)
        } else {
            Text(verbatim: "\(length.formatted(.number.locale(.app))) / \(limit.formatted(.number.locale(.app)))")
                .accessibilityLabel(Text(verbatim: String(localized: "\(length) of \(limit) characters", locale: .app)))
        }
    }
}
