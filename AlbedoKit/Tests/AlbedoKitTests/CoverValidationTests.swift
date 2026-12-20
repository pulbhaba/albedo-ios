@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

private func png(width: Int, height: Int, padding: Int = 0) -> Data {
    var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13]
    bytes += Array("IHDR".utf8)
    for value in [width, height] {
        bytes += [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }
    bytes += [8, 6, 0, 0, 0] + [UInt8](repeating: 0, count: padding)
    return Data(bytes)
}

private func jpeg(width: Int, height: Int) -> Data {
    var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00]
    bytes += [0xFF, 0xC0, 0x00, 0x11, 0x08, UInt8(height >> 8), UInt8(height & 0xFF),
              UInt8(width >> 8), UInt8(width & 0xFF), 0x03]
    bytes += [UInt8](repeating: 0, count: 12) + [0xFF, 0xD9]
    return Data(bytes)
}

private func webp(width: Int, height: Int) -> Data {
    var bytes = Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WEBP".utf8) + Array("VP8X".utf8)
    bytes += [10, 0, 0, 0, 0, 0, 0, 0]
    let wide = width - 1
    let high = height - 1
    bytes += [UInt8(wide & 0xFF), UInt8(wide >> 8 & 0xFF), UInt8(wide >> 16 & 0xFF)]
    bytes += [UInt8(high & 0xFF), UInt8(high >> 8 & 0xFF), UInt8(high >> 16 & 0xFF)]
    return Data(bytes)
}

struct CoverValidationTests {
    @Test func readsTypeAndSizeFromTheBytes() throws {
        let image = try CoverValidation.check(png(width: 600, height: 900)).get()
        #expect(image.mediaType == .png && image.width == 600 && image.height == 900 && image.isPortrait)
        let photo = try CoverValidation.check(jpeg(width: 1200, height: 800)).get()
        #expect(photo.mediaType == .jpeg && photo.width == 1200 && photo.height == 800 && !photo.isPortrait)
        let lossless = try CoverValidation.check(webp(width: 400, height: 600)).get()
        #expect(lossless.mediaType == .webp && lossless.width == 400 && lossless.height == 600)
    }

    @Test func refusesWhatTheServiceRefuses() {
        #expect(CoverValidation.check(Data()) == .failure(.empty))
        #expect(CoverValidation.check(Data("GIF89a......".utf8)) == .failure(.unsupportedType))
        #expect(CoverValidation.check(png(width: 199, height: 900)) == .failure(.tooSmall(width: 199, height: 900)))
        #expect(CoverValidation.check(png(width: 4001, height: 900)) == .failure(.tooBig(width: 4001, height: 900)))
        let big = png(width: 600, height: 900, padding: CoverValidation.maxBytes)
        #expect(CoverValidation.check(big) == .failure(.tooLarge(bytes: big.count)))
        #expect(CoverValidation.check(Data([0xFF, 0xD8, 0xFF, 0xD9])) == .failure(.unreadable))
    }

    @Test func formatsSizesInBinaryUnitsRoundedUp() {
        #expect(CoverValidation.formatSize(2 * 1024 * 1024) == "2 MB")
        #expect(CoverValidation.formatSize(2 * 1024 * 1024 + 1) == "2.1 MB")
        #expect(CoverValidation.formatSize(820 * 1024) == "820 KB")
        #expect(CoverValidation.formatSize(10) == "1 KB")
    }

    @Test func mapsUploadFailures() {
        #expect(CoverUploadFailure(ManuscriptRequestError(.status(413, message: ""))) == .tooLarge)
        #expect(CoverUploadFailure(ManuscriptRequestError(.status(415, message: ""))) == .unsupportedType)
        #expect(CoverUploadFailure(ManuscriptRequestError(.status(400, message: "Bad image."), field: "body"))
            == .rejected("Bad image."))
        #expect(CoverUploadFailure(ManuscriptRequestError(.unreachable)) == .other(.unreachable))
    }

    @Test func uploadsTheRawBytesWithTheirTypeAndTheToken() async throws {
        let (service, transport) = makeManuscriptsService { _ in response(200, manuscriptJSON) }
        let image = png(width: 600, height: 900)
        _ = try await service.uploadCover(novelId: "n1", image: image, mediaType: .png, transport: transport)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/manuscripts/n1/cover")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/png")
        #expect(request.httpBody == image)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
    }

    @Test func savesTheDraftWithTheConflictCheck() async throws {
        let answer = #"{"chapterId":"c1","title":"T","displayOrder":1,"status":"draft","updatedAt":"t2","#
            + #""body":"Hello","version":1}"#
        let (service, transport) = makeManuscriptsService { _ in response(200, answer) }
        let saved = try await service.save(novelId: "n1", chapterId: "c1",
                                           ChapterSaveInput(body: "Hello", baseUpdatedAt: "t1"))
        #expect(saved.updatedAt == "t2" && saved.body == "Hello")
        #expect(bodyText(try #require(transport.requests.first)) == #"{"baseUpdatedAt":"t1","body":"Hello"}"#)
        let (stale, _) = makeManuscriptsService { _ in response(409, #"{"error":"conflict","message":"Stale"}"#) }
        await #expect(throws: ManuscriptRequestError(.status(409, message: "Stale"))) {
            _ = try await stale.save(novelId: "n1", chapterId: "c1", ChapterSaveInput(body: "x", baseUpdatedAt: "t1"))
        }
    }

    @Test func aDraftWithoutUpdatedAtIsMalformed() async {
        let (service, _) = makeManuscriptsService { _ in
            response(200, #"{"chapterId":"c1","title":"T","displayOrder":1,"status":"draft","body":""}"#)
        }
        await #expect(throws: ManuscriptRequestError(.invalidResponse)) {
            _ = try await service.draft(novelId: "n1", chapterId: "c1")
        }
    }
}

struct CoverSizingTests {
    @Test func scalesTheLongEdgeDownTo1600AndNeverUp() {
        #expect(CoverSizing.targetSize(width: 4032, height: 3024) == (1600, 1200))
        #expect(CoverSizing.targetSize(width: 3000, height: 4000) == (1200, 1600))
        #expect(CoverSizing.targetSize(width: 8000, height: 6000) == (1600, 1200))
        #expect(CoverSizing.targetSize(width: 600, height: 900) == (600, 900))
    }

    @Test func convertsWhatCanBeMadeToFitAndRefusesTheRest() {
        #expect(CoverSizing.shouldConvert(.unsupportedType))
        #expect(CoverSizing.shouldConvert(.tooLarge(bytes: 5_000_000)))
        #expect(CoverSizing.shouldConvert(.tooBig(width: 4032, height: 3024)))
        #expect(CoverSizing.shouldConvert(.unreadable))
        #expect(!CoverSizing.shouldConvert(.empty))
        #expect(!CoverSizing.shouldConvert(.tooSmall(width: 100, height: 150)))
    }

    @Test func lowersTheQualityUntilTheJPEGFits() {
        var tried: [Double] = []
        let data = CoverSizing.firstFitting { quality in
            tried.append(quality)
            return Data(count: quality > 0.6 ? 3 * 1024 * 1024 : 1024 * 1024)
        }
        #expect(data?.count == 1024 * 1024)
        #expect(tried == [0.85, 0.75, 0.65, 0.55])
        #expect(CoverSizing.firstFitting { _ in Data(count: 3 * 1024 * 1024) } == nil)
    }
}
