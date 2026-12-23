#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Swift 側（iOS 15 ビルドターゲット設定の Runner）から、
/// iOS 16 最小ターゲットの FirebaseAuth Swift モジュールを直接 import せずに
/// Firebase 初期化・認証済み ID トークン取得を行うための Objective-C ブリッジ。
@interface VEffectFirebaseBridge : NSObject

/// FirebaseApp が未初期化の場合のみ GoogleService-Info.plist から初期化する
+ (void)ensureFirebaseConfigured;

/// 現在 Firebase Auth にログイン済みのユーザーが存在するか返す
+ (BOOL)isUserSignedIn;

/// GoogleService-Info.plist に設定された Firebase プロジェクトIDを返す
+ (nullable NSString *)firebaseProjectId;

/// 現在ログイン中ユーザーの有効な Firebase ID トークンを非同期取得する
+ (void)fetchCurrentUserIdTokenWithCompletion:(void (^)(NSString * _Nullable token, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
