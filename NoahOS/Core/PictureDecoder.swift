import Foundation
import ImageIO

/// Reads pictures the way every list and note in the app wants them: small, and the right way up.
nonisolated enum PictureDecoder {
    /// The picture at `url`, no more than `pixels` along its longer side. Reads the file, so a picture that is still in iCloud
    /// (see `ICloudFile`) must not be asked for unless it is meant to be downloaded.
    static func decode(_ url: URL, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,       // not the (often tiny or missing) embedded preview
            kCGImageSourceCreateThumbnailWithTransform: true,         // honour the camera's rotation
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The picture's size in pixels, as it is meant to be seen (turned if the camera turned it); nil if it cannot be read.
    static func pixelSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double, let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        let turned = ((properties[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5   // the orientations that put the sides the other way round
        return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}
