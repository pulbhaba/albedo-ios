import AlbedoKit
import SwiftUI

/// Shown under the latest published chapter.
struct EndOfChaptersView: View {
    let number: Int
    let palette: ReaderPalette

    var body: some View {
        VStack(spacing: 6) {
            Text("End of published chapters — check back soon")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("You are caught up with chapter \(number).")
                .font(.subheadline)
                .foregroundStyle(Color(palette.muted))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Color(palette.surface), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(palette.border), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reader.end")
    }
}

/// Previous and next chapter buttons.
struct ChapterNavigationBar: View {
    let navigation: ChapterNavigation
    let palette: ReaderPalette
    let open: (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            button(
                title: String(localized: "Previous"),
                systemImage: "chevron.left",
                target: navigation.previousChapterId,
                identifier: "reader.previous"
            )
            button(
                title: String(localized: "Next"),
                systemImage: "chevron.right",
                target: navigation.nextChapterId,
                identifier: "reader.next",
                trailingIcon: true
            )
        }
    }

    private func button(
        title: String,
        systemImage: String,
        target: String?,
        identifier: String,
        trailingIcon: Bool = false
    ) -> some View {
        Button {
            if let target { open(target) }
        } label: {
            HStack(spacing: 6) {
                if !trailingIcon { Image(systemName: systemImage) }
                Text(verbatim: title)
                if trailingIcon { Image(systemName: systemImage) }
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .foregroundStyle(Color(palette.text).opacity(target == nil ? 0.35 : 1))
            .background(Color(palette.surface), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(palette.border), lineWidth: 1))
        }
        .disabled(target == nil)
        .accessibilityIdentifier(identifier)
    }
}

/// The table of contents over the reader.
struct ContentsSheet: View {
    let reader: ReaderModel
    let palette: ReaderPalette
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch reader.contents {
                    case .idle, .loading:
                        LoadingStateView(label: String(localized: "Loading the table of contents…"))
                    case .failed(let error):
                        ErrorStateView(
                            title: String(localized: "The table of contents could not be loaded."),
                            error: error
                        ) {
                            Task { await reader.retryContents() }
                        }
                    case .loaded(let chapters) where chapters.isEmpty:
                        EmptyStateView(
                            systemImage: "doc.text",
                            title: String(localized: "No chapters published yet"),
                            message: String(localized: "Chapters appear here as soon as the author publishes them.")
                        )
                    case .loaded(let chapters):
                        ForEach(chapters) { chapter in
                            Button {
                                open(chapter.chapterId)
                            } label: {
                                ChapterRow(
                                    chapter: chapter,
                                    isCurrent: chapter.chapterId == reader.chapterId,
                                    textColor: Color(palette.text),
                                    mutedColor: Color(palette.muted)
                                )
                                .background(chapter.chapterId == reader.chapterId ? Color(palette.surface) : .clear)
                            }
                            .buttonStyle(.plain)
                            Divider().overlay(Color(palette.border))
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .background(Color(palette.background).ignoresSafeArea())
            .navigationTitle(Text("Table of contents"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(palette.background), for: .navigationBar)
            .toolbarColorScheme(palette.isDark ? .dark : .light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await reader.loadContents() }
    }
}

/// Theme, text size, font and line spacing, kept on this device.
struct ReaderSettingsSheet: View {
    @Binding var settings: ReaderSettings
    let palette: ReaderPalette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(selection: $settings.theme) {
                        ForEach(ReaderSettings.Theme.allCases, id: \.self) { theme in
                            Text(verbatim: theme.label).tag(theme)
                        }
                    } label: {
                        Text("Theme")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Theme")
                }
                Section {
                    HStack {
                        Button {
                            settings = settings.steppingFontSize(-1)
                        } label: {
                            Image(systemName: "textformat.size.smaller")
                                .accessibilityLabel(Text("Smaller text"))
                        }
                        .disabled(!settings.canDecreaseFontSize)
                        Spacer()
                        Text(verbatim: "\(settings.fontSize) pt").monospacedDigit()
                        Spacer()
                        Button {
                            settings = settings.steppingFontSize(1)
                        } label: {
                            Image(systemName: "textformat.size.larger")
                                .accessibilityLabel(Text("Larger text"))
                        }
                        .disabled(!settings.canIncreaseFontSize)
                    }
                    .buttonStyle(.borderless)
                } header: {
                    Text("Text size")
                }
                Section {
                    Picker(selection: $settings.fontFamily) {
                        ForEach(ReaderSettings.FontFamily.allCases, id: \.self) { family in
                            Text(verbatim: family.label).tag(family)
                        }
                    } label: {
                        Text("Font")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Font")
                }
                Section {
                    Picker(selection: $settings.lineSpacing) {
                        ForEach(ReaderSettings.LineSpacing.allCases, id: \.self) { spacing in
                            Text(verbatim: spacing.label).tag(spacing)
                        }
                    } label: {
                        Text("Line spacing")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Line spacing")
                }
            }
            .navigationTitle(Text("Reader settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Asks iOS for time to finish a save after the app leaves the foreground.
@MainActor
final class BackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin() {
        identifier = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
