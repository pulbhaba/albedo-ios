import AlbedoKit
import SwiftUI

extension ModerationProblem {
    var text: String {
        switch self {
        case .reasonRequired:
            String(localized: "Give a reason. The author sees it on their novel.")
        case .reasonTooLong:
            String(localized: "Keep the reason to \(ModerationRules.maxReason) characters or fewer.", locale: .app)
        case .reasonInvisible:
            String(localized: "Remove control or invisible formatting characters (line breaks and tabs are fine).")
        case .nameRequired:
            String(localized: "Enter a name.")
        case .nameTooLong:
            String(localized: "Keep the name to \(ModerationRules.maxGenreName) characters or fewer.", locale: .app)
        case .nameInvisible:
            String(localized: "Remove control or invisible formatting characters.")
        case .slugRequired:
            String(localized: "Enter a slug.")
        case .slugTooLong:
            String(localized: "Keep the slug to \(ModerationRules.maxSlug) characters or fewer.", locale: .app)
        case .slugFormat:
            String(localized: "Use lower-case letters and digits, with single hyphens between words.")
        }
    }
}

extension GenreFieldError {
    var text: String {
        switch self {
        case .rule(let problem): problem.text
        case .slugTaken(let slug): String(localized: "A genre with the slug “\(slug)” already exists.", locale: .app)
        }
    }
}

extension NovelModeration.State {
    var label: String {
        switch self {
        case .published: String(localized: "Published")
        case .takenDown: String(localized: "Taken down")
        }
    }

    var color: Color {
        switch self {
        case .published: Color.Theme.success
        case .takenDown: Color.Theme.error
        }
    }
}

extension NovelModeration {
    /// "Taken down by ana on 3 Dec 2026, 10:00." and the like.
    var summary: String {
        let time = AdminFormat.dateTime(actedAt)
        switch (state, actedBy, time) {
        case (.takenDown, let admin?, let time?):
            return String(localized: "Taken down by \(admin) on \(time).", locale: .app)
        case (.takenDown, _, _):
            return String(localized: "Taken down.")
        case (.published, let admin?, let time?):
            return String(localized: "Visible to readers. Restored by \(admin) on \(time).", locale: .app)
        case (.published, _, _):
            return String(localized: "Visible to readers. No administrator has acted on this novel.")
        }
    }
}

extension ModeratedNovelState.Done {
    var text: String {
        switch self {
        case .takenDown: String(localized: "The novel is taken down. Readers can no longer open it.")
        case .reasonChanged: String(localized: "The takedown reason was updated.")
        case .restored: String(localized: "The novel is restored. Readers can open it again.")
        }
    }
}

extension GenreDone {
    var text: String {
        switch self {
        case .added(let name): String(localized: "“\(name)” was added. Writers can choose it now.", locale: .app)
        case .renamed(let name): String(localized: "The genre is now called “\(name)”.", locale: .app)
        case .retired(let name): String(localized: "“\(name)” is retired. Writers can no longer choose it.",
            locale: .app)
        case .restored(let name): String(localized: "“\(name)” is back. Writers can choose it again.", locale: .app)
        }
    }
}

enum ModerationFormat {
    /// "3 published chapters · 12 favorites".
    static func counts(chapters: Int, favorites: Int) -> String {
        let published = String(localized: "\(chapters) published chapters", locale: .app)
        return published + " · " + String(localized: "\(favorites) favorites", locale: .app)
    }

    static func usedBy(_ count: Int) -> String {
        String(localized: "Used by \(count) novels", locale: .app)
    }
}
