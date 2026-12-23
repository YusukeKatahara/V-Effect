import AppIntents
import Foundation
import UserNotifications

/// ウェアラブル一発投稿（Siri / アクションボタン / Apple Watch ショートカット）および
/// 30秒以内の誤爆取り消し（Undo）通知を管理するネイティブモジュール。
enum VEffectInstantNotificationHelper {
  static let appGroupId = "group.com.veffect.app.vEffect"
  static let functionsRegion = "us-central1"

  static let undoCategoryId = "V_INSTANT_POST_UNDO"
  static let undoActionId = "UNDO_INSTANT_POST"

  static let confirmCategoryId = "V_INSTANT_POST_CONFIRM"
  static let confirmOpenActionId = "OPEN_INSTANT_PREVIEW"

  /// 通知アクションカテゴリを OS に登録する（AppDelegate 起動時に呼び出し）
  static func registerCategories() {
    let undoAction = UNNotificationAction(
      identifier: undoActionId,
      title: "取り消す（30秒以内）",
      options: [.destructive] // アプリを前面に出さず裏側で即キャンセル
    )
    let undoCategory = UNNotificationCategory(
      identifier: undoCategoryId,
      actions: [undoAction],
      intentIdentifiers: [],
      options: []
    )

    let openConfirmAction = UNNotificationAction(
      identifier: confirmOpenActionId,
      title: "確認して投稿",
      options: [.foreground]
    )
    let confirmCategory = UNNotificationCategory(
      identifier: confirmCategoryId,
      actions: [openConfirmAction],
      intentIdentifiers: [],
      options: []
    )

    let center = UNUserNotificationCenter.current()
    center.getNotificationCategories { existing in
      var merged = existing
      merged.insert(undoCategory)
      merged.insert(confirmCategory)
      center.setNotificationCategories(merged)
    }
  }

  /// Firebase Callable Function を標準 URLSession 経由で安全に呼び出す共通ヘルパー
  static func callCloudFunction(
    name: String,
    payload: [String: Any],
    timeoutSeconds: TimeInterval = 55,
    completion: @escaping ([String: Any]?, Error?) -> Void
  ) {
    VEffectFirebaseBridge.ensureFirebaseConfigured()

    guard let projectId = VEffectFirebaseBridge.firebaseProjectId(), !projectId.isEmpty else {
      completion(
        nil,
        NSError(
          domain: "com.veffect.app.instant",
          code: 500,
          userInfo: [NSLocalizedDescriptionKey: "Firebase プロジェクト設定が読み込めませんでした。"]
        )
      )
      return
    }

    VEffectFirebaseBridge.fetchCurrentUserIdToken { token, error in
      if let error = error {
        completion(nil, error)
        return
      }
      guard let idToken = token, !idToken.isEmpty else {
        completion(
          nil,
          NSError(
            domain: "com.veffect.app.instant",
            code: 401,
            userInfo: [NSLocalizedDescriptionKey: "認証トークンの取得に失敗しました。"]
          )
        )
        return
      }

      guard let url = URL(
        string: "https://\(functionsRegion)-\(projectId).cloudfunctions.net/\(name)"
      ) else {
        completion(
          nil,
          NSError(
            domain: "com.veffect.app.instant",
            code: 400,
            userInfo: [NSLocalizedDescriptionKey: "送信先URLが不正です。"]
          )
        )
        return
      }

      var request = URLRequest(url: url, timeoutInterval: timeoutSeconds)
      request.httpMethod = "POST"
      request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
      request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")

      do {
        request.httpBody = try JSONSerialization.data(
          withJSONObject: ["data": payload],
          options: []
        )
      } catch {
        completion(nil, error)
        return
      }

      URLSession.shared.dataTask(with: request) { data, response, reqError in
        if let reqError = reqError {
          completion(nil, reqError)
          return
        }
        guard let data = data else {
          completion(
            nil,
            NSError(
              domain: "com.veffect.app.instant",
              code: 502,
              userInfo: [NSLocalizedDescriptionKey: "サーバー応答が空です。"]
            )
          )
          return
        }

        do {
          let rawObj = try JSONSerialization.jsonObject(with: data, options: [])
          guard let json = rawObj as? [String: Any] else {
            completion(
              nil,
              NSError(
                domain: "com.veffect.app.instant",
                code: 502,
                userInfo: [NSLocalizedDescriptionKey: "サーバー応答の形式が不正です。"]
              )
            )
            return
          }

          if let errDict = json["error"] as? [String: Any] {
            let msg = errDict["message"] as? String ?? "サーバーエラーが発生しました。"
            completion(
              nil,
              NSError(
                domain: "com.veffect.app.instant",
                code: (response as? HTTPURLResponse)?.statusCode ?? 500,
                userInfo: [NSLocalizedDescriptionKey: msg]
              )
            )
            return
          }

          if let resultDict = json["result"] as? [String: Any] {
            completion(resultDict, nil)
            return
          }
          if let dataDict = json["data"] as? [String: Any] {
            completion(dataDict, nil)
            return
          }

          completion(json, nil)
        } catch {
          completion(nil, error)
        }
      }.resume()
    }
  }

  /// async / await ラッパー
  @available(iOS 15.0, *)
  static func callCloudFunctionAsync(
    name: String,
    payload: [String: Any],
    timeoutSeconds: TimeInterval = 55
  ) async throws -> [String: Any] {
    try await withCheckedThrowingContinuation { continuation in
      callCloudFunction(
        name: name,
        payload: payload,
        timeoutSeconds: timeoutSeconds
      ) { result, error in
        if let error = error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume(returning: result ?? [:])
        }
      }
    }
  }

  /// 一発投稿完了 ＋ 30秒 Undo ボタン付きのローカル通知を発火する
  /// （Apple Watch を装着している場合は手首にも自動ミラーリングされる）
  static func sendPostedWithUndoNotification(
    postId: String,
    taskName: String,
    newStreak: Int
  ) {
    let content = UNMutableNotificationContent()
    content.title = "🔥「\(taskName)」を一発投稿しました！"
    content.body = "連続\(newStreak)日達成！誤爆の場合は30秒以内に「取り消す」を押してください。"
    content.sound = .default
    content.categoryIdentifier = undoCategoryId
    content.userInfo = [
      "type": "instantPostUndo",
      "postId": postId,
      "taskName": taskName,
    ]

    let request = UNNotificationRequest(
      identifier: "veffect_instant_undo_\(postId)",
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request)
  }

  /// AI確信度が低い・プライバシー警告検知時に「1タップ確認」ローカル通知を発火する
  static func sendConfirmationNeededNotification(
    tempImagePath: String,
    suggestedTaskName: String,
    caption: String,
    captureSource: String,
    reasonText: String
  ) {
    let content = UNMutableNotificationContent()
    content.title = "🕶️ 写真の確認が必要です"
    content.body = reasonText.isEmpty
      ? "「\(suggestedTaskName)」で投稿しますか？タップして確認できます。"
      : "\(reasonText) タップして確認できます。"
    content.sound = .default
    content.categoryIdentifier = confirmCategoryId
    content.userInfo = [
      "type": "instantPostConfirm",
      "imagePath": tempImagePath,
      "taskName": suggestedTaskName,
      "caption": caption,
      "source": captureSource,
    ]

    let request = UNNotificationRequest(
      identifier: "veffect_instant_confirm_\(Int(Date().timeIntervalSince1970))",
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request)
  }

  /// 通知の「取り消す」アクション押下時に、アプリを開かずサーバーへ Undo を依頼する
  static func performUndoFromNotification(postId: String, completion: @escaping () -> Void) {
    guard VEffectFirebaseBridge.isUserSignedIn() else {
      completion()
      return
    }

    callCloudFunction(name: "undoInstantPost", payload: ["postId": postId]) { data, error in
      let content = UNMutableNotificationContent()
      if let error = error {
        content.title = "取り消しできませんでした"
        content.body = error.localizedDescription
      } else if let status = data?["status"] as? String,
                status == "undone" || status == "already_deleted" {
        content.title = "投稿を取り消しました"
        content.body = "フレンドへの通知もキャンセルされました。"
      } else {
        content.title = "取り消しを処理しました"
        content.body = "タイムラインをご確認ください。"
      }
      content.sound = .default

      let req = UNNotificationRequest(
        identifier: "veffect_instant_undone_\(postId)",
        content: content,
        trigger: nil
      )
      UNUserNotificationCenter.current().add(req) { _ in
        completion()
      }
    }
  }

  /// 一時確認プレビュー用の JPEG ファイルを App Group または一時領域に保存する
  static func saveTempPreviewImage(_ data: Data) -> String? {
    let baseDir = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroupId
    ) ?? FileManager.default.temporaryDirectory
    let fileURL = baseDir.appendingPathComponent(
      "v_instant_confirm_\(Int(Date().timeIntervalSince1970)).jpg"
    )
    do {
      try data.write(to: fileURL, options: [.atomic])
      return fileURL.path
    } catch {
      return nil
    }
  }

  /// App Group に同期されているユーザー設定を読み取る
  static func loadAppGroupSettings() -> (smartAutoPost: Bool, autoCaption: Bool, handledIds: Set<String>) {
    let defaults = UserDefaults(suiteName: appGroupId)
    let smartAutoPost = defaults?.object(forKey: "wearable_smart_auto_post") as? Bool ?? true
    let autoCaption = defaults?.object(forKey: "wearable_auto_caption") as? Bool ?? false

    var handled = Set<String>()
    if let lastHandled = defaults?.string(forKey: "wearable_last_handled_asset"),
       !lastHandled.isEmpty {
      handled.insert(lastHandled)
    }
    if let intentHandled = defaults?.stringArray(forKey: "wearable_intent_handled_assets") {
      handled.formUnion(intentHandled)
    }
    return (smartAutoPost, autoCaption, handled)
  }

  /// AppIntent で投稿済みの Asset ID を App Group に記録する
  static func recordIntentHandledAsset(_ assetId: String) {
    let defaults = UserDefaults(suiteName: appGroupId)
    var list = defaults?.stringArray(forKey: "wearable_intent_handled_assets") ?? []
    if !list.contains(assetId) {
      list.append(assetId)
      if list.count > 50 {
        list.removeFirst(list.count - 50)
      }
      defaults?.set(list, forKey: "wearable_intent_handled_assets")
    }
    defaults?.set(assetId, forKey: "wearable_last_handled_asset")
  }
}

/// iOS 16.0+ AppIntent:
/// Siri・AirPods・Apple Watch のショートカット・iPhone アクションボタンから
/// アプリを開かずに最新の Metaグラス（または直近の）写真を一発投稿する。
@available(iOS 16.0, *)
struct InstantPostHeroTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "ヒーロータスクを一発投稿"
  static var description = IntentDescription(
    "Metaグラス等で撮った最新写真をAIが自動判定し、V EFFECTへ一発投稿します。"
  )
  static var openAppWhenRun: Bool = false

  @Parameter(title: "タスク名（空欄ならAI自動判定）")
  var taskName: String?

  init() {}

  init(taskName: String?) {
    self.taskName = taskName
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard VEffectFirebaseBridge.isUserSignedIn() else {
      return .result(dialog: "V EFFECTにログインしてから実行してください。")
    }

    let settings = VEffectInstantNotificationHelper.loadAppGroupSettings()
    guard let photo = await WearablePhotoDetector.shared.fetchLatestPhotoForInstantIntent(
      handledAssetIds: settings.handledIds
    ) else {
      return .result(
        dialog: "投稿できる最新写真が見つかりませんでした。Metaグラスの写真がiPhoneに同期されているか確認してください。"
      )
    }

    let tzOffsetMinutes = TimeZone.current.secondsFromGMT() / 60
    let localHour = Calendar.current.component(.hour, from: Date())
    var payload: [String: Any] = [
      "imageBase64": photo.uploadImageBytes.base64EncodedString(),
      "captureSource": photo.captureSource,
      "autoPostOnly": settings.smartAutoPost,
      "useSuggestedCaption": settings.autoCaption,
      "tzOffsetMinutes": tzOffsetMinutes,
      "localHour": localHour,
    ]
    if let explicitTask = taskName?.trimmingCharacters(in: .whitespacesAndNewlines),
       !explicitTask.isEmpty {
      payload["taskName"] = explicitTask
    }

    do {
      let data = try await VEffectInstantNotificationHelper.callCloudFunctionAsync(
        name: "createInstantPost",
        payload: payload
      )
      guard let status = data["status"] as? String else {
        return .result(dialog: "投稿結果の取得に失敗しました。アプリからご確認ください。")
      }

      if status == "posted" {
        let postId = data["postId"] as? String ?? ""
        let postedTask = data["taskName"] as? String ?? "ヒーロータスク"
        let newStreak = data["newStreak"] as? Int ?? 1

        VEffectInstantNotificationHelper.recordIntentHandledAsset(photo.assetId)
        VEffectInstantNotificationHelper.sendPostedWithUndoNotification(
          postId: postId,
          taskName: postedTask,
          newStreak: newStreak
        )
        return .result(
          dialog: "「\(postedTask)」を投稿しました！連続\(newStreak)日目です。30秒以内なら通知から取り消せます。"
        )
      }

      if status == "needs_confirmation" {
        let suggestedTask = data["suggestedTaskName"] as? String ?? "ヒーロータスク"
        let privacyReason = data["privacyReason"] as? String ?? ""
        let suggestedCaption = data["suggestedCaption"] as? String ?? ""

        if let tempPath = VEffectInstantNotificationHelper.saveTempPreviewImage(
          photo.uploadImageBytes
        ) {
          VEffectInstantNotificationHelper.sendConfirmationNeededNotification(
            tempImagePath: tempPath,
            suggestedTaskName: suggestedTask,
            caption: suggestedCaption,
            captureSource: photo.captureSource,
            reasonText: privacyReason
          )
        }
        return .result(
          dialog: "安全確認が必要なため自動公開を保留しました。届いた通知をタップして確認してください。"
        )
      }

      return .result(dialog: "処理が完了しました。")
    } catch {
      return .result(dialog: "投稿中にエラーが発生しました。通信環境を確認してください。")
    }
  }
}

/// Siri 音声フレーズおよびショートカットアプリへの自動登録プロバイダー
@available(iOS 16.0, *)
struct VEffectInstantAppShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: InstantPostHeroTaskIntent(),
      phrases: [
        "\(.applicationName)でヒーロータスクを投稿",
        "\(.applicationName)に一発投稿",
        "Post hero task on \(.applicationName)",
      ],
      shortTitle: "一発投稿",
      systemImageName: "flame.fill"
    )
  }
}
