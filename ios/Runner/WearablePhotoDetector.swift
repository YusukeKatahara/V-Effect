import Foundation
import ImageIO
import Photos
import UIKit

/// Metaグラス（Ray-Ban Meta 等）で撮影された当日未投稿の写真を
/// iOS 標準の PhotoKit / ImageIO で高速検知するヘルパー。
final class WearablePhotoDetector {
  static let shared = WearablePhotoDetector()

  private init() {}

  /// 検知結果のペイロード
  struct DetectedPhotoPayload {
    let assetId: String
    let make: String
    let model: String
    let captureSource: String
    let createdAtMs: Int64
    let thumbnailBytes: Data
    let aiPreviewBytes: Data
    let uploadImageBytes: Data
  }

  /// EXIF の Make / Model が Meta 製スマートグラスか判定する
  static func isMetaGlassesExif(make: String?, model: String?) -> Bool {
    let normalizedMake = (make ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let normalizedModel = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let combined = "\(normalizedMake) \(normalizedModel)"
    if combined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return false
    }
    if combined.contains("ray-ban") || combined.contains("rayban") {
      return true
    }
    if combined.contains("oakley meta") || combined.contains("meta ai") {
      return true
    }
    if normalizedMake == "meta" || normalizedMake.hasPrefix("meta ") {
      return true
    }
    return false
  }

  /// 現在の写真ライブラリ権限ステータスを文字列で返す
  func currentPermissionStatusString() -> String {
    let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    return Self.statusToString(status)
  }

  /// 写真ライブラリ権限を明示的にリクエストする
  func requestPermission(completion: @escaping (String) -> Void) {
    PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
      DispatchQueue.main.async {
        completion(Self.statusToString(status))
      }
    }
  }

  private static func statusToString(_ status: PHAuthorizationStatus) -> String {
    switch status {
    case .authorized:
      return "authorized"
    case .limited:
      return "limited"
    case .denied, .restricted:
      return "denied"
    case .notDetermined:
      return "notDetermined"
    @unknown default:
      return "notDetermined"
    }
  }

  /// Flutter MethodChannel 向け：当日撮影された最新の未処理 Metaグラス写真を検知する
  func detectLatestMetaGlassPhoto(
    handledAssetIds: Set<String>,
    requestPermission: Bool,
    onlyToday: Bool,
    completion: @escaping (DetectedPhotoPayload?) -> Void
  ) {
    let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    if status == .authorized || status == .limited {
      DispatchQueue.global(qos: .userInitiated).async {
        let found = self.scanPhotosSynchronously(
          handledAssetIds: handledAssetIds,
          onlyToday: onlyToday,
          metaGlassesOnly: true,
          fallbackMaxAgeMinutes: nil
        )
        DispatchQueue.main.async {
          completion(found)
        }
      }
      return
    }

    if status == .notDetermined && requestPermission {
      PHPhotoLibrary.requestAuthorization(for: .readWrite) { nextStatus in
        if nextStatus == .authorized || nextStatus == .limited {
          DispatchQueue.global(qos: .userInitiated).async {
            let found = self.scanPhotosSynchronously(
              handledAssetIds: handledAssetIds,
              onlyToday: onlyToday,
              metaGlassesOnly: true,
              fallbackMaxAgeMinutes: nil
            )
            DispatchQueue.main.async {
              completion(found)
            }
          }
        } else {
          DispatchQueue.main.async {
            completion(nil)
          }
        }
      }
      return
    }

    DispatchQueue.main.async {
      completion(nil)
    }
  }

  /// AppIntent（Siri / アクションボタン / Watchショートカット）向け：
  /// 1. 当日最新の未処理 Metaグラス写真を最優先で検索
  /// 2. 見つからない場合は、直近30分以内の最新未処理写真をフォールバック対象とする
  func fetchLatestPhotoForInstantIntent(
    handledAssetIds: Set<String>
  ) async -> DetectedPhotoPayload? {
    let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    guard status == .authorized || status == .limited else {
      return nil
    }

    return await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        // まず Metaグラス写真を優先探索
        if let metaPhoto = self.scanPhotosSynchronously(
          handledAssetIds: handledAssetIds,
          onlyToday: true,
          metaGlassesOnly: true,
          fallbackMaxAgeMinutes: nil
        ) {
          continuation.resume(returning: metaPhoto)
          return
        }

        // フォールバック：直近30分以内に撮られた未処理写真（iPhoneカメラ・他社グラス等）
        let recentPhoto = self.scanPhotosSynchronously(
          handledAssetIds: handledAssetIds,
          onlyToday: true,
          metaGlassesOnly: false,
          fallbackMaxAgeMinutes: 30
        )
        continuation.resume(returning: recentPhoto)
      }
    }
  }

  /// PhotoKit のアセットを新しい順に最大15件スキャンして条件に合う1件を返す
  private func scanPhotosSynchronously(
    handledAssetIds: Set<String>,
    onlyToday: Bool,
    metaGlassesOnly: Bool,
    fallbackMaxAgeMinutes: Int?
  ) -> DetectedPhotoPayload? {
    let options = PHFetchOptions()
    options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    options.fetchLimit = 15

    let now = Date()
    let lowerBoundDate: Date
    if let minutes = fallbackMaxAgeMinutes {
      lowerBoundDate = now.addingTimeInterval(TimeInterval(-minutes * 60))
    } else if onlyToday {
      lowerBoundDate = Calendar.current.startOfDay(for: now)
    } else {
      lowerBoundDate = now.addingTimeInterval(-24 * 60 * 60)
    }

    options.predicate = NSPredicate(
      format: "mediaType == %d AND creationDate >= %@",
      PHAssetMediaType.image.rawValue,
      lowerBoundDate as NSDate
    )

    let assets = PHAsset.fetchAssets(with: options)
    guard assets.count > 0 else { return nil }

    let requestOptions = PHImageRequestOptions()
    requestOptions.isSynchronous = true
    requestOptions.deliveryMode = .highQualityFormat
    requestOptions.isNetworkAccessAllowed = true

    for index in 0..<assets.count {
      let asset = assets.object(at: index)
      if handledAssetIds.contains(asset.localIdentifier) {
        continue
      }

      var rawImageData: Data?
      PHImageManager.default().requestImageDataAndOrientation(
        for: asset,
        options: requestOptions
      ) { data, _, _, _ in
        rawImageData = data
      }

      guard let data = rawImageData else { continue }
      let (make, model) = Self.extractMakeAndModel(from: data)
      let isMetaGlass = Self.isMetaGlassesExif(make: make, model: model)

      if metaGlassesOnly && !isMetaGlass {
        continue
      }

      guard let uiImage = UIImage(data: data) else { continue }
      let normalizedImage = Self.normalizeOrientation(uiImage)
      guard
        let thumbData = Self.resizeAndCompress(normalizedImage, maxDimension: 240, quality: 0.72),
        let aiData = Self.resizeAndCompress(normalizedImage, maxDimension: 512, quality: 0.72),
        let uploadData = Self.resizeAndCompress(normalizedImage, maxDimension: 1920, quality: 0.82)
      else {
        continue
      }

      let createdMs = Int64((asset.creationDate ?? now).timeIntervalSince1970 * 1000.0)
      return DetectedPhotoPayload(
        assetId: asset.localIdentifier,
        make: make ?? "",
        model: model ?? "",
        captureSource: isMetaGlass ? "meta_glasses" : "shortcut",
        createdAtMs: createdMs,
        thumbnailBytes: thumbData,
        aiPreviewBytes: aiData,
        uploadImageBytes: uploadData
      )
    }

    return nil
  }

  /// ImageIO を使って EXIF / TIFF メタデータから撮影メーカー・機種名を抽出する
  private static func extractMakeAndModel(from data: Data) -> (String?, String?) {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    else {
      return (nil, nil)
    }

    let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
    let make = tiff?[kCGImagePropertyTIFFMake] as? String
    let model = tiff?[kCGImagePropertyTIFFModel] as? String
    return (make, model)
  }

  /// EXIF 回転情報を焼き込んで正立画像にする
  private static func normalizeOrientation(_ image: UIImage) -> UIImage {
    if image.imageOrientation == .up {
      return image
    }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
    return renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: image.size))
    }
  }

  /// 長辺を [maxDimension] 以下に縮小して JPEG Data 化する
  private static func resizeAndCompress(
    _ image: UIImage,
    maxDimension: CGFloat,
    quality: CGFloat
  ) -> Data? {
    let maxSide = max(image.size.width, image.size.height)
    let scale = maxSide > maxDimension ? (maxDimension / maxSide) : 1.0
    let targetSize = CGSize(
      width: max(1, floor(image.size.width * scale)),
      height: max(1, floor(image.size.height * scale))
    )

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    let resized = renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
    return resized.jpegData(compressionQuality: quality)
  }
}
