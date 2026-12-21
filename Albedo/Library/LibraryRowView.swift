import AlbedoKit
import SwiftUI

/// A library row: cover, title, author, the reader's place, unread chapters,
/// the latest chapter, a "New chapter" badge, and the read and remove actions.
/// Tapping the novel opens its page.
struct LibraryRowView: View {
    let item: LibraryNovel
    let novelsBaseURL: URL?
    let canRemove: Bool
    let isOpening: Bool
    let read: () -> Void
    let remove: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var reading: LibraryReading { item.reading }
    private var novel: Novel { item.novel }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: NovelsRoute.novel(id: novel.id)) {
                summary
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library.item.\(novel.id)")
            actions
        }
        .padding(12)
        .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
    }

    // MARK: Summary

    private var summary: some View {
        HStack(alignment: .top, spacing: 14) {
            if !dynamicTypeSize.isAccessibilitySize {
                CoverView(novel: novel, novelsBaseURL: novelsBaseURL)
                    .frame(width: 76)
            }
            VStack(alignment: .leading, spacing: 6) {
                if reading.hasNewChapter {
                    BadgeView(text: String(localized: "New chapter"), color: Color.Theme.link)
                        .accessibilityIdentifier("library.new.\(novel.id)")
                }
                Text(verbatim: novel.title)
                    .font(.app(.headline))
                    .foregroundStyle(Color.Theme.textPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                if let author = novel.authorLabel {
                    Text(verbatim: author)
                        .font(.app(.subheadline))
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                HStack(spacing: 8) {
                    if let status = novel.completionStatus {
                        BadgeView(text: status.label, color: status.color)
                    }
                    Text(verbatim: NovelFormat.chapters(novel.publishedChapterCount))
                        .font(.app(.caption))
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                progressLine
                if let latest = item.latestChapter {
                    Text(verbatim: LibraryFormat.latest(latest))
                        .font(.app(.caption))
                        .foregroundStyle(Color.Theme.textSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.app(.footnote, weight: .semibold))
                .foregroundStyle(Color.Theme.textSecondary)
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The place and the unread count on one line when they fit, else on two;
    /// neither is cut short.
    private var progressLine: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                placeText
                unreadText
            }
            VStack(alignment: .leading, spacing: 4) {
                placeText
                unreadText
            }
        }
    }

    private var placeText: some View {
        Text(verbatim: LibraryFormat.place(reading))
            .font(.app(.caption))
            .foregroundStyle(Color.Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var unreadText: some View {
        Group {
            switch reading.state {
            case .notStarted:
                EmptyView()
            case .reading:
                Text(verbatim: LibraryFormat.unread(reading.unread))
                    .font(.app(.caption, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .foregroundStyle(Color.Theme.textPrimary)
                    .background(Color.Theme.raisedSurface, in: Capsule())
            case .caughtUp:
                Text("Caught up")
                    .font(.app(.caption))
                    .foregroundStyle(Color.Theme.success)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private var actions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button(action: read) {
                HStack(spacing: 6) {
                    if isOpening { ProgressView().controlSize(.small) }
                    Text(verbatim: reading.continueChapterId == nil
                         ? String(localized: "Start reading")
                         : String(localized: "Continue reading"))
                }
            }
            .buttonStyle(CompactButtonStyle(prominent: true))
            .disabled(isOpening)
            // Each row has the same buttons: VoiceOver names the novel.
            .accessibilityLabel(Text(verbatim: reading.continueChapterId == nil
                ? String(localized: "Start reading “\(novel.title)”", locale: .app)
                : String(localized: "Continue reading “\(novel.title)”", locale: .app)))
            .accessibilityIdentifier("library.read.\(novel.id)")
            Button(role: .destructive, action: remove) {
                Text("Remove from library")
            }
            .buttonStyle(CompactButtonStyle(prominent: false))
            .disabled(!canRemove)
            .accessibilityLabel(Text(verbatim: String(localized: "Remove “\(novel.title)” from library", locale: .app)))
            .accessibilityIdentifier("library.remove.\(novel.id)")
        }
        // Both buttons as tall as the taller one.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A smaller filled (prominent) or outlined button for actions in a row.
private struct CompactButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.app(.subheadline, weight: .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Color.Theme.textPrimary)
            .background(
                prominent
                    ? (configuration.isPressed ? Color.Theme.primaryPressed : Color.Theme.primary)
                    : (configuration.isPressed ? Color.Theme.raisedSurface : Color.Theme.background),
                in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius)
                    .stroke(prominent ? Color.clear : Color.Theme.border, lineWidth: 1)
            )
            .opacity(isEnabled ? 1 : 0.6)
    }
}

/// Library row texts.
enum LibraryFormat {
    /// "Read up to chapter 3 of 12", "Started reading" or "Not started".
    static func place(_ reading: LibraryReading) -> String {
        guard reading.continueChapterId != nil else { return String(localized: "Not started") }
        guard let number = reading.chapterNumber else { return String(localized: "Started reading") }
        if reading.totalChapters > 0 {
            return String(localized: "Read up to chapter \(number) of \(reading.totalChapters)", locale: .app)
        }
        return String(localized: "Read up to chapter \(number)", locale: .app)
    }

    /// "2 unread chapters".
    static func unread(_ count: Int) -> String {
        String(localized: "\(count) unread chapters", locale: .app)
    }

    /// "Latest: Chapter 12 · The Storm · 3 days ago".
    static func latest(_ chapter: LatestChapter, now: Date = Date()) -> String {
        var parts = [String(localized: "Latest: Chapter \(chapter.number)", locale: .app)]
        let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { parts.append(title) }
        if let date = ServiceTime.parse(chapter.publishedAt) {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = .app
            formatter.unitsStyle = .full
            // "now" and "yesterday" rather than "in 0 seconds".
            formatter.dateTimeStyle = .named
            parts.append(formatter.localizedString(for: min(date, now), relativeTo: now))
        }
        return parts.joined(separator: " · ")
    }
}
