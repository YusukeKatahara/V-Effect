import Flutter
import UIKit
import UserNotifications
import ActivityKit
import google_mobile_ads

@main
@objc class AppDelegate: FlutterAppDelegate {
  lazy var flutterEngine = FlutterEngine(name: "veffect_flutter_engine")

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    flutterEngine.run()
    GeneratedPluginRegistrant.register(with: self.flutterEngine)

    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
      VEffectInstantNotificationHelper.registerCategories()
    }

    let channel = FlutterMethodChannel(
      name: "com.veffect.app/live_activity",
      binaryMessenger: flutterEngine.binaryMessenger
    )

    channel.setMethodCallHandler({
      [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in

      switch call.method {
      case "startActivity":
        if #available(iOS 16.2, *) {
          guard let args = call.arguments as? [String: Any],
                let taskName = args["taskName"] as? String,
                let progress = args["progress"] as? Double,
                let status = args["status"] as? String,
                let statusMessage = args["statusMessage"] as? String else {
            result(FlutterError(code: "INVALID_ARGUMENT", message: "Arguments missing", details: nil))
            return
          }

          let imageBytesData = args["imageBytes"] as? FlutterStandardTypedData
          let data = imageBytesData?.data

          self?.startLiveActivity(taskName: taskName, progress: progress, status: status, statusMessage: statusMessage, imageBytes: data, result: result)
        } else {
          result(FlutterError(code: "UNSUPPORTED_PLATFORM", message: "iOS 16.1 or higher is required", details: nil))
        }

      case "updateActivity":
        if #available(iOS 16.2, *) {
          guard let args = call.arguments as? [String: Any],
                let progress = args["progress"] as? Double,
                let status = args["status"] as? String,
                let statusMessage = args["statusMessage"] as? String else {
            result(FlutterError(code: "INVALID_ARGUMENT", message: "Arguments missing", details: nil))
            return
          }
          self?.updateLiveActivity(progress: progress, status: status, statusMessage: statusMessage, result: result)
        } else {
          result(FlutterError(code: "UNSUPPORTED_PLATFORM", message: "iOS 16.1 or higher is required", details: nil))
        }

      case "stopActivity":
        if #available(iOS 16.2, *) {
          guard let args = call.arguments as? [String: Any],
                let progress = args["progress"] as? Double,
                let status = args["status"] as? String,
                let statusMessage = args["statusMessage"] as? String else {
            result(FlutterError(code: "INVALID_ARGUMENT", message: "Arguments missing", details: nil))
            return
          }
          self?.stopLiveActivity(progress: progress, status: status, statusMessage: statusMessage, result: result)
        } else {
          result(FlutterError(code: "UNSUPPORTED_PLATFORM", message: "iOS 16.1 or higher is required", details: nil))
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    })

    // 通知制御（チャット既読時に該当チャットのOS通知センター通知をピンポイント消去）用 MethodChannel
    let notificationChannel = FlutterMethodChannel(
      name: "com.veffect.app/notifications",
      binaryMessenger: flutterEngine.binaryMessenger
    )
    notificationChannel.setMethodCallHandler({ (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
      switch call.method {
      case "clearChatNotifications":
        guard let args = call.arguments as? [String: Any],
              let chatId = args["chatId"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "chatId is required", details: nil))
          return
        }
        if #available(iOS 10.0, *) {
          UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let targetThread = "dm_\(chatId)"
            let matchingIds = notifications.filter { notif in
              if notif.request.content.threadIdentifier == targetThread {
                return true
              }
              if let cId = notif.request.content.userInfo["chatId"] as? String, cId == chatId {
                return true
              }
              return false
            }.map { $0.request.identifier }

            if !matchingIds.isEmpty {
              UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: matchingIds)
            }
            result(matchingIds.count)
          }
        } else {
          result(0)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    })

    // ウェアラブル（Metaグラス EXIF検知・写真ライブラリ権限）用 MethodChannel
    let wearableChannel = FlutterMethodChannel(
      name: "com.veffect.app/wearable_capture",
      binaryMessenger: flutterEngine.binaryMessenger
    )
    wearableChannel.setMethodCallHandler({ (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
      switch call.method {
      case "getPhotoPermissionStatus":
        result(WearablePhotoDetector.shared.currentPermissionStatusString())

      case "requestPhotoPermission":
        WearablePhotoDetector.shared.requestPermission { status in
          result(status)
        }

      case "detectLatestMetaGlassPhoto":
        let args = call.arguments as? [String: Any] ?? [:]
        let handledArray = args["handledAssetIds"] as? [String] ?? []
        let requestPermission = args["requestPermission"] as? Bool ?? false
        let onlyToday = args["onlyToday"] as? Bool ?? true

        WearablePhotoDetector.shared.detectLatestMetaGlassPhoto(
          handledAssetIds: Set(handledArray),
          requestPermission: requestPermission,
          onlyToday: onlyToday
        ) { payload in
          guard let payload = payload else {
            result(nil)
            return
          }
          result([
            "assetId": payload.assetId,
            "make": payload.make,
            "model": payload.model,
            "captureSource": payload.captureSource,
            "createdAtMs": payload.createdAtMs,
            "thumbnailBytes": FlutterStandardTypedData(bytes: payload.thumbnailBytes),
            "aiPreviewBytes": FlutterStandardTypedData(bytes: payload.aiPreviewBytes),
            "uploadImageBytes": FlutterStandardTypedData(bytes: payload.uploadImageBytes),
          ])
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    })

    // カスタム広告ファクトリを "customNativeAd" というIDで登録
    let factory = MyNativeAdFactory()
    FLTGoogleMobileAdsPlugin.registerNativeAdFactory(
        flutterEngine,
        factoryId: "customNativeAd",
        nativeAdFactory: factory
    )

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// 一発投稿の 30秒Undo アクションおよび確認プレビュー通知タップをネイティブ側で処理
  @available(iOS 10.0, *)
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    let categoryId = response.notification.request.content.categoryIdentifier

    if response.actionIdentifier == VEffectInstantNotificationHelper.undoActionId,
       let postId = userInfo["postId"] as? String, !postId.isEmpty {
      VEffectInstantNotificationHelper.performUndoFromNotification(postId: postId) {
        completionHandler()
      }
      return
    }

    if categoryId == VEffectInstantNotificationHelper.confirmCategoryId,
       let imagePath = userInfo["imagePath"] as? String, !imagePath.isEmpty {
      var components = URLComponents()
      components.scheme = "veffect"
      components.host = "instant-preview"
      components.queryItems = [
        URLQueryItem(name: "imagePath", value: imagePath),
        URLQueryItem(name: "taskName", value: userInfo["taskName"] as? String ?? ""),
        URLQueryItem(name: "caption", value: userInfo["caption"] as? String ?? ""),
        URLQueryItem(name: "source", value: userInfo["source"] as? String ?? "meta_glasses"),
      ]
      if let url = components.url {
        DispatchQueue.main.async {
          UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
      }
      completionHandler()
      return
    }

    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }

  override func application(
    _ application: UIApplication,
    configurationForConnecting connectingSceneSession: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
  }

  // MARK: - Live Activity Management

  @available(iOS 16.2, *)
  private func startLiveActivity(taskName: String, progress: Double, status: String, statusMessage: String, imageBytes: Data?, result: @escaping FlutterResult) {
    // 既存のアップロードLive Activityをすべて終了させる
    stopExistingActivities()
    
    // サムネイル画像の保存または削除
    if let data = imageBytes {
      saveImageToAppGroup(data: data)
    } else {
      removeImageFromAppGroup()
    }
    
    let attributes = VEffectUploadAttributes(taskName: taskName)
    let contentState = VEffectUploadAttributes.ContentState(
      progress: progress,
      status: status,
      statusMessage: statusMessage
    )
    
    do {
      let activity = try Activity<VEffectUploadAttributes>.request(
        attributes: attributes,
        content: ActivityContent(state: contentState, staleDate: nil),
        pushType: nil
      )
      result(activity.id)
    } catch {
      result(FlutterError(code: "START_FAILED", message: "Failed to start Live Activity: \(error.localizedDescription)", details: nil))
    }
  }
  
  private func saveImageToAppGroup(data: Data) {
    guard let sharedContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.veffect.app.vEffect") else {
      print("LiveActivity: App Group container URL is nil")
      return
    }
    let fileURL = sharedContainer.appendingPathComponent("upload_thumbnail.jpg")
    
    // 画像データを一度UIImageに変換し、サムネイルサイズにリサイズする
    guard let image = UIImage(data: data) else {
      print("LiveActivity: Failed to create UIImage from data")
      return
    }
    
    // サムネイルサイズ（高さ最大240、元画像のアスペクト比を維持）にリサイズ
    let maxImageHeight: CGFloat = 240
    let scaleFactor = maxImageHeight / image.size.height
    let finalScale = min(scaleFactor, 1.0)
    
    let scaledWidth = image.size.width * finalScale
    let scaledHeight = image.size.height * finalScale
    
    // UIGraphicsImageRendererFormatを使用し、スケールを1.0に強制設定します。
    // これを行わないとデバイスのデフォルト解像度（2xや3x）が適用され、
    // メモリ消費量が非常に大きくなってWidgetの表示制限（グレーボックス化）に引っかかります。
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: scaledWidth, height: scaledHeight), format: format)
    
    let resizedImage = renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: CGSize(width: scaledWidth, height: scaledHeight)))
    }
    
    // 圧縮率を下げて（JPEGで品質0.7程度）データサイズを数KBに抑える
    guard let resizedData = resizedImage.jpegData(compressionQuality: 0.7) else {
      print("LiveActivity: Failed to compress resized image")
      return
    }
    
    do {
      // ロック画面でもアクセス可能なオプション（noFileProtection）を追加して書き込み
      try resizedData.write(to: fileURL, options: [.atomic, .noFileProtection])
      
      // ファイル保護レベルを「なし」に明示的に設定（二重の安全策）
      var attributes = [FileAttributeKey: Any]()
      attributes[.protectionKey] = FileProtectionType.none
      try FileManager.default.setAttributes(attributes, ofItemAtPath: fileURL.path)
      
      print("LiveActivity: Successfully saved resized thumbnail image to App Group. Size: \(resizedData.count) bytes")
    } catch {
      print("LiveActivity: Failed to save thumbnail image to App Group: \(error.localizedDescription)")
    }
  }
  
  private func removeImageFromAppGroup() {
    guard let sharedContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.veffect.app.vEffect") else {
      return
    }
    let fileURL = sharedContainer.appendingPathComponent("upload_thumbnail.jpg")
    try? FileManager.default.removeItem(at: fileURL)
  }
  
  @available(iOS 16.2, *)
  private func updateLiveActivity(progress: Double, status: String, statusMessage: String, result: @escaping FlutterResult) {
    let contentState = VEffectUploadAttributes.ContentState(
      progress: progress,
      status: status,
      statusMessage: statusMessage
    )
    
    Task {
      for activity in Activity<VEffectUploadAttributes>.activities {
        await activity.update(ActivityContent(state: contentState, staleDate: nil))
      }
      result(nil)
    }
  }
  
  @available(iOS 16.2, *)
  private func stopLiveActivity(progress: Double, status: String, statusMessage: String, result: @escaping FlutterResult) {
    let contentState = VEffectUploadAttributes.ContentState(
      progress: progress,
      status: status,
      statusMessage: statusMessage
    )
    
    Task {
      // 完了ステータスを15秒間表示したのち、自動的にロック画面から非表示にします
      let autoDismissDate = Date(timeIntervalSinceNow: 15)
      for activity in Activity<VEffectUploadAttributes>.activities {
        await activity.end(ActivityContent(state: contentState, staleDate: nil), dismissalPolicy: .after(autoDismissDate))
      }
      result(nil)
    }
  }
  
  @available(iOS 16.2, *)
  private func stopExistingActivities() {
    for activity in Activity<VEffectUploadAttributes>.activities {
      Task {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
    }
  }
}

// MARK: - Activity Attributes
// Widget ターゲット側と完全に同一の定義（シグネチャ）を持たせることで、
// 別モジュール間でも ActivityKit が正しくメッセージデータのシリアライズ・デシリアライズを行い動作します。
public struct VEffectUploadAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var progress: Double
        public var status: String
        public var statusMessage: String

        public init(progress: Double, status: String, statusMessage: String) {
            self.progress = progress
            self.status = status
            self.statusMessage = statusMessage
        }
    }

    public var taskName: String

    public init(taskName: String) {
        self.taskName = taskName
    }
}
