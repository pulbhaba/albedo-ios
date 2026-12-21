import AlbedoKit
import SwiftUI

/// A screen pushed on the Novels tab.
enum NovelsRoute: Hashable {
    case novel(id: String)
    case chapter(novelId: String, chapterId: String)
}

/// The tab whose navigation stack shows a novel page or the reader.
enum NovelsStack: Hashable {
    case novels
    case library
}

extension View {
    /// Novel pages and the reader, pushed on the Novels or Library tab.
    func novelsDestinations(model: AppModel, stack: NovelsStack) -> some View {
        navigationDestination(for: NovelsRoute.self) { route in
            switch route {
            case .novel(let id):
                NovelPageView(model: model, novelId: id, stack: stack)
            case .chapter(let novelId, let chapterId):
                ReaderView(model: model, novelId: novelId, chapterId: chapterId, stack: stack)
            }
        }
    }
}

extension CompletionStatus {
    var label: String {
        switch self {
        case .ongoing: String(localized: "Ongoing")
        case .completed: String(localized: "Completed")
        case .hiatus: String(localized: "On hiatus")
        }
    }

    var color: Color {
        switch self {
        case .ongoing: Color.Theme.link
        case .completed: Color.Theme.success
        case .hiatus: Color.Theme.warning
        }
    }
}

extension CatalogSort {
    var label: String {
        switch self {
        case .updated: String(localized: "Recently updated")
        case .popular: String(localized: "Most popular")
        case .new: String(localized: "Newest")
        case .title: String(localized: "Title (A–Z)")
        }
    }
}

extension ReaderSettings.Theme {
    var label: String {
        switch self {
        case .dark: String(localized: "Dark")
        case .light: String(localized: "Light")
        case .sepia: String(localized: "Sepia")
        }
    }
}

extension ReaderSettings.FontFamily {
    var label: String {
        switch self {
        case .serif: String(localized: "Serif")
        case .sans: String(localized: "Sans")
        }
    }
}

extension ReaderSettings.LineSpacing {
    var label: String {
        switch self {
        case .compact: String(localized: "Compact")
        case .normal: String(localized: "Normal")
        case .relaxed: String(localized: "Relaxed")
        }
    }
}

extension ContentError {
    /// What went wrong, for an error state. `notFound` is described by each screen.
    var message: String {
        switch self {
        case .unreachable:
            String(localized: "Could not reach the server. Check your connection and try again.")
        case .malformed:
            String(localized: "The service sent an unexpected response. Try again in a moment.")
        case .forbidden:
            String(localized: "Your account does not have reader access. Ask an administrator if you need it.")
        case .signedOut:
            String(localized: "Your session has ended. Sign in again.")
        case .notFound:
            String(localized: "This item could not be found.")
        case .server(let status, _):
            // The service's own (English) text is never shown.
            switch status {
            case 429: String(localized: "Too many requests. Wait a moment and try again.")
            case 409: String(localized: "This changed elsewhere. Reload and try again.")
            case 400..<500: String(localized: "The service did not accept this request. Reload and try again.")
            default: String(localized: "Something went wrong on the server. Try again in a moment.")
            }
        }
    }
}

enum NovelFormat {
    /// "12 chapters".
    static func chapters(_ count: Int) -> String {
        String(localized: "\(count) chapters", locale: .app)
    }

    /// "In 4 libraries".
    static func libraries(_ count: Int) -> String {
        String(localized: "In \(count) libraries", locale: .app)
    }

    /// "Updated 3 days ago", or `nil` without a valid time.
    static func updated(_ value: String?, now: Date = Date()) -> String? {
        guard let date = ServiceTime.parse(value) else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = .app
        formatter.unitsStyle = .full
        let relative = formatter.localizedString(for: min(date, now), relativeTo: now)
        return String(localized: "Updated \(relative)", locale: .app)
    }
}

extension Color {
    init(_ rgb: RGBColor, opacity: Double) {
        self.init(.sRGB, red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255,
                  opacity: opacity)
    }
}

// MARK: List and page states

/// A centred spinner with a label, for content that is loading.
struct LoadingStateView: View {
    let label: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(verbatim: label)
                .appFont(.subheadline)
                .foregroundStyle(Color.Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
        .accessibilityElement(children: .combine)
    }
}

/// An empty list or a missing item: a title, an explanation and optional actions.
struct EmptyStateView<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(verbatim: title).appFont(.title2, weight: .bold).foregroundStyle(Color.Theme.textPrimary)
            } icon: {
                Image(systemName: systemImage).foregroundStyle(Color.Theme.textSecondary)
            }
        } description: {
            Text(verbatim: message).appFont(.subheadline).foregroundStyle(Color.Theme.textSecondary)
        } actions: {
            actions
        }
    }
}

extension EmptyStateView where Actions == EmptyView {
    init(systemImage: String, title: String, message: String) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}

/// A failed load with the reason and "Try again" when retrying can help.
struct ErrorStateView: View {
    let title: String
    let error: ContentError
    /// Replaces the error's own message (administration screens word it themselves).
    var message: String?
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(verbatim: title).appFont(.title2, weight: .bold).foregroundStyle(Color.Theme.textPrimary)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.Theme.error)
            }
        } description: {
            Text(verbatim: message ?? error.message).appFont(.subheadline)
                .foregroundStyle(Color.Theme.textSecondary)
        } actions: {
            if error.isRetryable {
                Button("Try again", action: retry)
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
                    .accessibilityIdentifier("state.retry")
            }
        }
    }
}

/// A small coloured label, such as the completion status.
struct BadgeView: View {
    let text: String
    let color: Color

    var body: some View {
        Text(verbatim: text)
            .appFont(.caption, weight: .semibold)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.4), lineWidth: 1))
    }
}

// MARK: Covers

/// A novel's cover: the uploaded or linked image, else (and when it fails)
/// a generated cover with the title's initials. Images load without a token.
struct CoverView: View {
    let source: CoverSource
    let generated: GeneratedCover

    init(novel: Novel, novelsBaseURL: URL?) {
        source = novelsBaseURL.map { Covers.source(for: novel, novelsBaseURL: $0) } ?? .generated
        generated = GeneratedCover(id: novel.id, title: novel.title)
    }

    var body: some View {
        Color.Theme.raisedSurface
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                switch source {
                case .image(let url):
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure:
                            GeneratedCoverView(cover: generated)
                        default:
                            Color.Theme.raisedSurface
                        }
                    }
                case .generated:
                    GeneratedCoverView(cover: generated)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.Theme.border, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// The gradient cover with initials, matching the web app's colours.
struct GeneratedCoverView: View {
    let cover: GeneratedCover

    var body: some View {
        // hsl(h 45% 32%) and hsl(h+40 55% 16%) as hue, saturation and brightness.
        LinearGradient(
            colors: [
                Color(hue: Double(cover.hue) / 360, saturation: 0.62, brightness: 0.464),
                Color(hue: Double(cover.secondHue) / 360, saturation: 0.71, brightness: 0.248)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            GeometryReader { geometry in
                Text(verbatim: cover.initials)
                    .readingFont(fixedSize: max(geometry.size.width * 0.34, 8), weight: .semibold)
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .padding(.horizontal, geometry.size.width * 0.1)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}
