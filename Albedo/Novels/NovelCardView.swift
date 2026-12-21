import AlbedoKit
import SwiftUI

/// A catalog row: cover, title, author, status, chapters and last update.
struct NovelCardView: View {
    let novel: Novel
    let genres: [Genre]
    let novelsBaseURL: URL?

    private var genreNames: String {
        novel.genres.prefix(3).map { Genre.name(for: $0, in: genres) }.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CoverView(novel: novel, novelsBaseURL: novelsBaseURL)
                .frame(width: 76)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: novel.title)
                    .appFont(.headline)
                    .foregroundStyle(Color.Theme.textPrimary)
                    .lineLimit(2)
                if let author = novel.authorLabel {
                    Text(verbatim: author)
                        .appFont(.subheadline)
                        .foregroundStyle(Color.Theme.textSecondary)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    if let status = novel.completionStatus {
                        BadgeView(text: status.label, color: status.color)
                    }
                    Text(verbatim: NovelFormat.chapters(novel.publishedChapterCount))
                        .appFont(.caption)
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                if let updated = NovelFormat.updated(novel.latestChapterPublishedAt) {
                    Text(verbatim: updated)
                        .appFont(.caption)
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                if !novel.genres.isEmpty {
                    Text(verbatim: genreNames)
                        .appFont(.caption)
                        .foregroundStyle(Color.Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .appFont(.footnote, weight: .semibold)
                .foregroundStyle(Color.Theme.textSecondary)
                .padding(.top, 4)
        }
        .padding(12)
        .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("novel.\(novel.id)")
    }
}
