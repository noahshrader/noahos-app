import Testing
import Foundation
import CoreGraphics
@testable import NoahOSCore

@Suite struct ThumbnailCacheTests {
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("thumbs-\(UUID().uuidString)") }

    private func picture(alpha: CGImageAlphaInfo) -> CGImage {
        let context = CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: alpha.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
        return context.makeImage()!
    }

    @Test func aKeptPictureComesBackAndAnotherKeyHasNone() {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = ThumbnailCache.key(path: "/v/a.png", modified: 5, pixels: 176)
        #expect(ThumbnailCache.image(forKey: key, in: directory) == nil)
        ThumbnailCache.store(picture(alpha: .noneSkipLast), forKey: key, in: directory)
        let back = ThumbnailCache.image(forKey: key, in: directory)
        #expect(back?.width == 8 && back?.height == 6)
        #expect(ThumbnailCache.image(forKey: ThumbnailCache.key(path: "/v/a.png", modified: 6, pixels: 176), in: directory) == nil)   // replaced picture
        #expect(ThumbnailCache.image(forKey: ThumbnailCache.key(path: "/v/a.png", modified: 5, pixels: 88), in: directory) == nil)    // other size
    }

    @Test func aPictureWithTransparencyKeepsIt() {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = ThumbnailCache.key(path: "/v/b.png", modified: 1, pixels: 176)
        ThumbnailCache.store(picture(alpha: .premultipliedLast), forKey: key, in: directory)
        let back = ThumbnailCache.image(forKey: key, in: directory)
        #expect(back != nil && back?.alphaInfo != CGImageAlphaInfo.none && back?.alphaInfo != .noneSkipLast)
    }

    @Test func pruneForgetsOnlyWhatHasNotBeenUsedForLong() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = ThumbnailCache.key(path: "/old", modified: 1, pixels: 1), recent = ThumbnailCache.key(path: "/recent", modified: 1, pixels: 1)
        for key in [old, recent] { ThumbnailCache.store(picture(alpha: .noneSkipLast), forKey: key, in: directory) }
        let longAgo = Date().addingTimeInterval(-ThumbnailCache.lifetime - 3600)
        try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: directory.appendingPathComponent(old).path)
        ThumbnailCache.prune(in: directory)
        #expect(ThumbnailCache.image(forKey: old, in: directory) == nil)
        #expect(ThumbnailCache.image(forKey: recent, in: directory) != nil)
    }

    @Test func aPictureUsedAfterAWhileIsNotForgotten() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = ThumbnailCache.key(path: "/used", modified: 1, pixels: 1)
        ThumbnailCache.store(picture(alpha: .noneSkipLast), forKey: key, in: directory)
        let file = directory.appendingPathComponent(key)
        let old = Date().addingTimeInterval(-ThumbnailCache.lifetime + 3600)      // an hour from being forgotten
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        #expect(ThumbnailCache.image(forKey: key, in: directory) != nil)
        let renewed = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        #expect(renewed.timeIntervalSinceNow > -60)
    }
}
