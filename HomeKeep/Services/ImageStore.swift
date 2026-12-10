import UIKit
import ImageIO

/// Loads photos from SwiftData blobs or from the bundled demo files, decodes them at the size
/// they're needed, and caches them by memory cost.
final class ImageStore {
    static let shared = ImageStore()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.totalCostLimit = 220 * 1024 * 1024
    }

    /// Where an image comes from: stored bytes first, then a bundled JPEG by name.
    struct Source {
        var data: Data?
        var bundledName: String?
        var key: String
    }

    /// Decodes an image no larger than `maxPixel` on its longest side.
    func image(_ source: Source, maxPixel: Int) -> UIImage? {
        let key = "\(source.key)@\(maxPixel)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let imageSource: CGImageSource?
        if let data = source.data {
            imageSource = CGImageSourceCreateWithData(data as CFData, nil)
        } else if let name = source.bundledName,
                  let url = Bundle.main.url(forResource: name, withExtension: "jpg") {
            imageSource = CGImageSourceCreateWithURL(url as CFURL, nil)
        } else {
            imageSource = nil
        }
        guard let imageSource else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
        return image
    }

    /// Re-encodes a photo (HEIC, PNG or JPEG) as a JPEG no larger than `maxPixel`, for storing.
    static func jpeg(from data: Data, maxPixel: Int = 2400, quality: CGFloat = 0.85) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: quality)
    }

    // MARK: - Convenience

    static func source(for point: CapturePoint) -> Source {
        Source(data: point.panorama, bundledName: point.bundledPanoramaName, key: "pano-\(point.uuid)-\(point.panorama?.count ?? 0)")
    }

    /// Full-resolution panorama for the 360° viewer.
    func panorama(_ source: Source) -> UIImage? { image(source, maxPixel: 4096) }

    /// A flat crop of an equirectangular panorama around a direction. Good for thumbnails and
    /// headers near the horizon.
    func panoramaCrop(_ source: Source, yaw: Double, pitch: Double = 0,
                      fieldOfView: Double = 70, aspect: Double = 4.0 / 3.0) -> UIImage? {
        let key = "crop-\(source.key)-\(Int(yaw))-\(Int(pitch))-\(Int(fieldOfView))-\(Int(aspect * 100))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let pano = image(source, maxPixel: 2048), let cg = pano.cgImage else { return nil }

        let width = Double(cg.width), height = Double(cg.height)
        let cropW = width * fieldOfView / 360
        let cropH = min(height * 0.9, cropW / aspect)
        let wrapped = (yaw.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        // Keep the crop inside the image; crops across the seam are nudged, not stitched.
        let centerX = min(max(wrapped / 360 * width, cropW / 2), width - cropW / 2)
        let centerY = (90 - pitch) / 180 * height
        let originY = min(max(centerY - cropH / 2, 0), height - cropH)
        let rect = CGRect(x: centerX - cropW / 2, y: originY, width: cropW, height: cropH).integral
        guard let cropped = cg.cropping(to: rect) else { return nil }

        let result = UIImage(cgImage: cropped)
        cache.setObject(result, forKey: key, cost: cropped.bytesPerRow * cropped.height)
        return result
    }

    // MARK: - Model helpers (call on the main actor; they read SwiftData models)

    /// The best photo for a spot: the current item's photo, else a crop of the room's panorama.
    func photo(for spot: Spot, maxPixel: Int = 1200) -> UIImage? {
        if let item = spot.currentItem, item.photo != nil || item.bundledPhotoName != nil,
           let img = image(Source(data: item.photo, bundledName: item.bundledPhotoName,
                                  key: "item-\(item.uuid)-\(item.photo?.count ?? 0)"), maxPixel: maxPixel) {
            return img
        }
        guard let yaw = spot.panoYaw, let point = spot.room?.primaryPoint else { return nil }
        return panoramaCrop(Self.source(for: point), yaw: yaw, pitch: spot.panoPitch ?? 0, fieldOfView: 45, aspect: 1.3)
    }

    /// A thumbnail for a room card.
    func thumbnail(for room: Room) -> UIImage? {
        guard let point = room.primaryPoint else { return nil }
        return panoramaCrop(Self.source(for: point), yaw: point.startYaw, pitch: 0, fieldOfView: 80, aspect: 1.45)
    }

    func cover(for home: Home) -> UIImage? {
        image(Source(data: home.coverPhoto, bundledName: home.bundledCoverName,
                     key: "cover-\(home.uuid)-\(home.coverPhoto?.count ?? 0)"), maxPixel: 1400)
    }
}
