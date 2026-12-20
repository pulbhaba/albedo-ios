import Foundation

/// Image types the novels service accepts for `PUT /manuscripts/{id}/cover`.
public enum CoverMediaType: String, CaseIterable, Sendable {
    case jpeg = "image/jpeg"
    case png = "image/png"
    case webp = "image/webp"
}

/// A cover the writer picked, checked against the service limits.
public struct CoverImage: Equatable, Sendable {
    public let data: Data
    public let mediaType: CoverMediaType
    public let width: Int
    public let height: Int

    /// Covers display at 2:3; other shapes are cropped.
    public var isPortrait: Bool {
        abs(Double(width) / Double(height) - 2.0 / 3.0) <= 0.05
    }
}

/// Why a picked image cannot be uploaded.
public enum CoverProblem: Equatable, Sendable, Error {
    /// Not a JPEG, PNG or WebP image.
    case unsupportedType
    case empty
    /// Larger than `CoverValidation.maxBytes`.
    case tooLarge(bytes: Int)
    /// The size could not be read: damaged, or not what it claims to be.
    case unreadable
    case tooSmall(width: Int, height: Int)
    case tooBig(width: Int, height: Int)
}

/// The service's cover limits (web `covers.ts`): JPEG, PNG or WebP, at most
/// 2 MiB, each side 200–4000 pixels. The type and size are read from the
/// bytes, never from a file name.
public enum CoverValidation {
    public static let maxBytes = 2 * 1024 * 1024
    public static let minSide = 200
    public static let maxSide = 4000

    public static func check(_ data: Data) -> Result<CoverImage, CoverProblem> {
        guard let type = mediaType(of: data) else {
            return .failure(data.isEmpty ? .empty : .unsupportedType)
        }
        guard data.count <= maxBytes else { return .failure(.tooLarge(bytes: data.count)) }
        guard let (width, height) = dimensions(of: data, type: type), width > 0, height > 0 else {
            return .failure(.unreadable)
        }
        if width < minSide || height < minSide { return .failure(.tooSmall(width: width, height: height)) }
        if width > maxSide || height > maxSide { return .failure(.tooBig(width: width, height: height)) }
        return .success(CoverImage(data: data, mediaType: type, width: width, height: height))
    }

    /// The type from the file signature.
    public static func mediaType(of data: Data) -> CoverMediaType? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if bytes.count == 12, bytes.starts(with: Array("RIFF".utf8)), Array(bytes[8..<12]) == Array("WEBP".utf8) {
            return .webp
        }
        return nil
    }

    /// "1.4 MB", "820 KB": binary units, rounded up so a file just over the
    /// limit never reads as "2 MB".
    public static func formatSize(_ bytes: Int) -> String {
        if bytes >= 1024 * 1024 {
            let tenths = (Double(bytes) / (1024 * 1024) * 10).rounded(.up) / 10
            let text = String(format: "%.1f", tenths)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + " MB"
        }
        return "\(max(1, Int((Double(bytes) / 1024).rounded(.up)))) KB"
    }

    // MARK: Dimensions

    static func dimensions(of data: Data, type: CoverMediaType) -> (Int, Int)? {
        let bytes = [UInt8](data)
        switch type {
        case .png: return pngSize(bytes)
        case .jpeg: return jpegSize(bytes)
        case .webp: return webpSize(bytes)
        }
    }

    private static func bigEndian(_ bytes: [UInt8], _ offset: Int, _ count: Int) -> Int? {
        guard offset >= 0, offset + count <= bytes.count else { return nil }
        return bytes[offset..<offset + count].reduce(0) { $0 << 8 | Int($1) }
    }

    private static func littleEndian(_ bytes: [UInt8], _ offset: Int, _ count: Int) -> Int? {
        guard offset >= 0, offset + count <= bytes.count else { return nil }
        return bytes[offset..<offset + count].reversed().reduce(0) { $0 << 8 | Int($1) }
    }

    /// The `IHDR` chunk follows the signature.
    private static func pngSize(_ bytes: [UInt8]) -> (Int, Int)? {
        guard bytes.count >= 24, Array(bytes[12..<16]) == Array("IHDR".utf8),
              let width = bigEndian(bytes, 16, 4), let height = bigEndian(bytes, 20, 4)
        else { return nil }
        return (width, height)
    }

    /// The first start-of-frame marker (`SOF0`–`SOF15`, except `DHT`, `JPG`, `DAC`).
    private static func jpegSize(_ bytes: [UInt8]) -> (Int, Int)? {
        var offset = 2
        while offset + 4 <= bytes.count {
            guard bytes[offset] == 0xFF else { return nil }
            let marker = bytes[offset + 1]
            if marker == 0xFF { offset += 1; continue }
            if marker == 0xD8 || marker == 0x01 || (0xD0...0xD7).contains(marker) { offset += 2; continue }
            guard let length = bigEndian(bytes, offset + 2, 2), length >= 2 else { return nil }
            if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                guard let height = bigEndian(bytes, offset + 5, 2), let width = bigEndian(bytes, offset + 7, 2) else {
                    return nil
                }
                return (width, height)
            }
            offset += 2 + length
        }
        return nil
    }

    /// `VP8 ` (lossy), `VP8L` (lossless) or `VP8X` (extended) at offset 12.
    private static func webpSize(_ bytes: [UInt8]) -> (Int, Int)? {
        guard bytes.count >= 30 else { return nil }
        switch String(bytes: bytes[12..<16], encoding: .ascii) {
        case "VP8 ":
            guard bytes[23] == 0x9D, bytes[24] == 0x01, bytes[25] == 0x2A,
                  let width = littleEndian(bytes, 26, 2), let height = littleEndian(bytes, 28, 2)
            else { return nil }
            return (width & 0x3FFF, height & 0x3FFF)
        case "VP8L":
            guard bytes[20] == 0x2F, let bits = littleEndian(bytes, 21, 4) else { return nil }
            return ((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1)
        case "VP8X":
            guard let width = littleEndian(bytes, 24, 3), let height = littleEndian(bytes, 27, 3) else { return nil }
            return (width + 1, height + 1)
        default:
            return nil
        }
    }
}

/// Why a cover upload or removal failed, for its message (web `getCoverApiError`).
public enum CoverUploadFailure: Equatable, Sendable {
    case tooLarge
    case unsupportedType
    /// `400`: the service's message, empty when it sent none.
    case rejected(String)
    case other(ContentError)

    public init(_ failure: ManuscriptRequestError) {
        switch failure.error.statusCode {
        case 413: self = .tooLarge
        case 415: self = .unsupportedType
        case 400: self = .rejected(failure.error.serverMessage)
        default: self = .other(ContentError(failure.error))
        }
    }
}

/// How a picked photo that does not fit the limits is made to fit: scaled
/// down (never up) to a long edge of 1600 px, the size the service stores
/// covers at, and saved as JPEG at the first quality that is under 2 MiB.
public enum CoverSizing {
    public static let maxLongEdge = 1600
    public static let qualities: [Double] = [0.85, 0.75, 0.65, 0.55, 0.45, 0.35]

    /// Whether the picked file should be converted rather than refused: an
    /// image type the service does not take (such as HEIC), too many bytes,
    /// too many pixels, or a header this check cannot read. Empty files and
    /// images too small to be a cover are refused as they are.
    public static func shouldConvert(_ problem: CoverProblem) -> Bool {
        switch problem {
        case .unsupportedType, .tooLarge, .tooBig, .unreadable: true
        case .empty, .tooSmall: false
        }
    }

    /// The size after scaling the long edge down to `maxLongEdge`, keeping the shape.
    public static func targetSize(
        width: Int,
        height: Int,
        maxLongEdge: Int = maxLongEdge
    ) -> (width: Int, height: Int) {
        let longEdge = max(width, height)
        guard longEdge > maxLongEdge, longEdge > 0 else { return (width, height) }
        let scale = Double(maxLongEdge) / Double(longEdge)
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }

    /// The first encoding of `encode(quality)` that fits the byte limit, or `nil`.
    public static func firstFitting(_ encode: (Double) -> Data?) -> Data? {
        for quality in qualities {
            if let data = encode(quality), !data.isEmpty, data.count <= CoverValidation.maxBytes { return data }
        }
        return nil
    }
}
