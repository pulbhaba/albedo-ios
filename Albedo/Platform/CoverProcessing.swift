import AlbedoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares a picked photo for upload away from the main actor. A file that
/// already fits the limits is sent as it is; anything else the device can
/// read (HEIC, a large camera photo, too many pixels) is downsampled with
/// ImageIO to a long edge of 1600 px (the size the service stores) and saved
/// as JPEG at the first quality under 2 MiB. Images too small for a cover are
/// refused, never scaled up.
enum CoverProcessing {
    /// The checked image and a small preview to show while it waits for upload.
    struct Prepared: @unchecked Sendable {
        let image: CoverImage
        let preview: CGImage?
    }

    static func prepare(_ data: Data) async -> Result<Prepared, CoverProblem> {
        await Task.detached(priority: .userInitiated) {
            let checked = CoverValidation.check(data)
            switch checked {
            case .success(let image):
                return .success(Prepared(image: image, preview: thumbnail(of: data, maxPixels: 360)))
            case .failure(let problem):
                guard CoverSizing.shouldConvert(problem), let converted = downsampledJPEG(data) else {
                    return .failure(problem)
                }
                return CoverValidation.check(converted)
                    .map { Prepared(image: $0, preview: thumbnail(of: converted, maxPixels: 360)) }
            }
        }.value
    }

    /// The photo scaled to `CoverSizing.maxLongEdge` (upright) as JPEG under the byte limit.
    static func downsampledJPEG(_ data: Data) -> Data? {
        guard let image = thumbnail(of: data, maxPixels: CoverSizing.maxLongEdge) else { return nil }
        return CoverSizing.firstFitting { quality in
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil
            ) else { return nil }
            let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            CGImageDestinationAddImage(destination, image, options)
            return CGImageDestinationFinalize(destination) ? output as Data : nil
        }
    }

    /// Decodes only what is needed for `maxPixels` on the long edge, applying the photo's orientation.
    static func thumbnail(of data: Data, maxPixels: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
