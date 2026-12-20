import AlbedoKit
import Observation
import PhotosUI
import SwiftUI
import UIKit

extension CoverProblem {
    var text: String {
        switch self {
        case .unsupportedType:
            String(localized: "Choose a JPEG, PNG, or WebP image.")
        case .empty:
            String(localized: "This file is empty. Choose another image.")
        case .tooLarge(let bytes):
            String(localized: """
                This image is \(CoverValidation.formatSize(bytes)), larger than the \
                \(CoverValidation.formatSize(CoverValidation.maxBytes)) limit. Choose a smaller one.
                """, locale: .app)
        case .unreadable:
            String(localized: "This image could not be read. It may be damaged. Choose another image.")
        case .tooSmall(let width, let height):
            String(localized: "This image is \(width) × \(height) pixels. Each side must be at least 200 pixels.",
                locale: .app)
        case .tooBig(let width, let height):
            String(localized: "This image is \(width) × \(height) pixels. Each side must be at most 4000 pixels.",
                locale: .app)
        }
    }
}

extension CoverUploadFailure {
    var text: String {
        switch self {
        case .tooLarge: String(localized: "This image is larger than 2 MB. Choose a smaller one.")
        case .unsupportedType: String(localized: "Covers must be JPEG, PNG, or WebP images.")
        case .rejected(let message):
            message.isEmpty
                ? String(localized: "This image cannot be used. Choose another JPEG, PNG, or WebP file.")
                : message
        case .other(let error): error.writerMessage
        }
    }
}

/// Picking, checking, uploading and removing a novel's cover.
@MainActor
@Observable
final class CoverUploadModel {
    enum Message: Equatable {
        case uploaded
        case removed
        case cancelled
        case failed(String)
    }

    private(set) var selected: CoverImage?
    /// A small decoded preview of `selected`, made once when it is picked.
    private(set) var preview: UIImage?
    private(set) var problem: CoverProblem?
    private(set) var isChecking = false
    private(set) var isUploading = false
    private(set) var progress = 0.0
    private(set) var isRemoving = false
    private(set) var message: Message?

    private let novelId: String
    private let service: ManuscriptsService?
    private var upload: Task<Void, Never>?
    /// Changes with every pick, so a slow load of an older pick is dropped.
    private var pick = 0

    init(novelId: String, service: ManuscriptsService?) {
        self.novelId = novelId
        self.service = service
    }

    /// Loads the picked photo and prepares it off the main actor
    /// (`CoverProcessing`): a file within the limits is used as it is, any
    /// other photo the device can read is scaled down and saved as JPEG.
    func choose(_ item: PhotosPickerItem?) async {
        guard let item, !isUploading else { return }
        pick += 1
        let current = pick
        isChecking = true
        problem = nil
        message = nil
        defer { if current == pick { isChecking = false } }
        let data = try? await item.loadTransferable(type: Data.self)
        guard current == pick else { return }
        guard let data else {
            selected = nil
            problem = .unreadable
            return
        }
        let prepared = await CoverProcessing.prepare(data)
        guard current == pick else { return }
        switch prepared {
        case .success(let result):
            selected = result.image
            preview = result.preview.map { UIImage(cgImage: $0) }
        case .failure(let failure):
            selected = nil
            preview = nil
            problem = failure
        }
    }

    func discard() {
        guard !isUploading else { return }
        pick += 1
        selected = nil
        preview = nil
        problem = nil
    }

    /// Uploads the selected image; `uploaded` gets the novel with its new
    /// cover, or `nil` after a cancel (the service may have stored it anyway,
    /// so the novel is loaded again).
    func start(uploaded: @escaping @MainActor (Manuscript?) -> Void) {
        guard let service, let image = selected, !isUploading else { return }
        isUploading = true
        progress = 0
        message = nil
        let novelId = novelId
        let transport = ProgressUploadTransport { [weak self] fraction in
            Task { @MainActor in self?.progress = fraction }
        }
        upload = Task {
            defer {
                isUploading = false
                upload = nil
            }
            do throws(ManuscriptRequestError) {
                let novel = try await service.uploadCover(
                    novelId: novelId, image: image.data, mediaType: image.mediaType, transport: transport
                )
                selected = nil
                preview = nil
                message = .uploaded
                uploaded(novel)
            } catch {
                // "Cancel upload" is not a failure, but the request may have
                // reached the service: check what it has now.
                if Task.isCancelled {
                    message = .cancelled
                    uploaded(nil)
                } else {
                    message = .failed(CoverUploadFailure(error).text)
                }
            }
        }
    }

    func cancel() {
        upload?.cancel()
    }

    /// Removes the uploaded cover; `removed` runs once the service confirmed it.
    func remove(removed: @escaping @MainActor () -> Void) {
        guard let service, !isRemoving else { return }
        isRemoving = true
        message = nil
        let novelId = novelId
        Task {
            defer { isRemoving = false }
            do throws(ManuscriptRequestError) {
                try await service.deleteCover(novelId: novelId)
                message = .removed
                removed()
            } catch {
                message = .failed(CoverUploadFailure(error).text)
            }
        }
    }
}

/// The cover part of the novel settings: preview, PhotosPicker, the checked
/// image with Upload and Discard, progress with Cancel, and Remove uploaded cover.
struct CoverUploadField: View {
    let novel: Manuscript
    let model: AppModel
    let cover: CoverUploadModel
    let changed: (Manuscript?) -> Void

    @State private var item: PhotosPickerItem?
    @State private var confirmsRemove = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                preview.frame(width: 72)
                VStack(alignment: .leading, spacing: 8) {
                    let hasImage = cover.selected != nil || novel.coverImageUrl != nil
                    PhotosPicker(selection: $item, matching: .images) {
                        Text(hasImage
                             ? String(localized: "Choose another image")
                             : String(localized: "Choose an image"))
                    }
                    .buttonStyle(.bordered)
                    .disabled(cover.isUploading)
                    .accessibilityIdentifier("cover.choose")
                    Text(verbatim: String(localized: """
                        Any photo at least 200 pixels on each side. Larger photos are scaled down \
                        to 1600 pixels and sent as JPEG. A 2:3 portrait image works best; other shapes are cropped.
                        """))
                        .font(.caption)
                        .foregroundStyle(Color.Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if cover.isChecking {
                Text("Checking the image…").font(.footnote).foregroundStyle(Color.Theme.textSecondary)
            }
            if let problem = cover.problem {
                Text(verbatim: problem.text)
                    .font(.footnote)
                    .foregroundStyle(Color.Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("cover.problem")
            }
            if let image = cover.selected { selectedImage(image) }
            if let message = cover.message { messageView(message) }
            if novel.coverImageUrl != nil, cover.selected == nil {
                HStack {
                    Text("An uploaded cover is set.").font(.footnote).foregroundStyle(Color.Theme.textSecondary)
                    Button("Remove uploaded cover") { confirmsRemove = true }
                        .font(.footnote.weight(.semibold))
                        .disabled(cover.isRemoving || cover.isUploading)
                        .accessibilityIdentifier("cover.remove")
                }
            }
        }
        .onChange(of: item) { _, item in
            Task { await cover.choose(item) }
        }
        .alert(Text("Remove the uploaded cover?"), isPresented: $confirmsRemove) {
            Button("Remove cover", role: .destructive) {
                cover.remove { changed(nil) }
            }
            Button("Keep cover", role: .cancel) {}
        } message: {
            Text(Covers.externalURL(novel.coverUrl) != nil
                 ? String(localized: "The image is deleted. Readers see the cover from the image URL instead.")
                 : String(localized: "The image is deleted. Readers see a generated cover until you add another."))
        }
    }

    @ViewBuilder private var preview: some View {
        if cover.selected != nil, let picture = cover.preview {
            Image(uiImage: picture)
                .resizable()
                .scaledToFill()
                .frame(width: 72, height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(Text("Selected cover image"))
        } else {
            ManuscriptCoverView(novel: novel, model: model)
        }
    }

    private func selectedImage(_ image: CoverImage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: summary(image))
                .font(.footnote)
                .foregroundStyle(Color.Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if cover.isUploading {
                ProgressView(value: cover.progress) {
                    Text(verbatim: String(localized: "Uploading… \(Int((cover.progress * 100).rounded()))%",
                        locale: .app))
                        .font(.caption)
                }
                .accessibilityLabel(Text("Cover upload"))
                .accessibilityValue(Text(verbatim: cover.progress.formatted(
                    .percent.precision(.fractionLength(0)).locale(.app)
                )))
                Button("Cancel upload", action: cover.cancel)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("cover.cancel")
            } else {
                HStack(spacing: 10) {
                    Button("Upload cover") { cover.start { changed($0) } }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.Theme.primary)
                        .accessibilityIdentifier("cover.upload")
                    Button("Discard") {
                        item = nil
                        cover.discard()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(10)
        .background(Color.Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func summary(_ image: CoverImage) -> String {
        var text = String(localized: "\(image.width) × \(image.height) pixels", locale: .app) + " · "
            + CoverValidation.formatSize(image.data.count)
        if !image.isPortrait { text += " · " + String(localized: "not 2:3, the edges are cropped") }
        return text
    }

    @ViewBuilder
    private func messageView(_ message: CoverUploadModel.Message) -> some View {
        switch message {
        case .uploaded: NoticeView(tone: .success, message: String(localized: "Cover uploaded."))
        case .removed: NoticeView(tone: .success, message: String(localized: "Uploaded cover removed."))
        case .cancelled: NoticeView(tone: .info, message: String(localized: "Upload cancelled."))
        case .failed(let text): NoticeView(tone: .error, message: text).accessibilityIdentifier("cover.error")
        }
    }
}
