#import "VEffectFirebaseBridge.h"
@import FirebaseCore;
@import FirebaseAuth;

@implementation VEffectFirebaseBridge

+ (void)ensureFirebaseConfigured {
  if ([FIRApp defaultApp] == nil) {
    [FIRApp configure];
  }
}

+ (BOOL)isUserSignedIn {
  [self ensureFirebaseConfigured];
  return [FIRAuth auth].currentUser != nil;
}

+ (nullable NSString *)firebaseProjectId {
  [self ensureFirebaseConfigured];
  return [FIRApp defaultApp].options.projectID;
}

+ (void)fetchCurrentUserIdTokenWithCompletion:(void (^)(NSString * _Nullable token, NSError * _Nullable error))completion {
  [self ensureFirebaseConfigured];
  FIRUser *user = [FIRAuth auth].currentUser;
  if (user == nil) {
    NSError *err = [NSError errorWithDomain:@"com.veffect.app.auth"
                                       code:401
                                   userInfo:@{NSLocalizedDescriptionKey: @"ユーザーがログインしていません。"}];
    completion(nil, err);
    return;
  }

  [user getIDTokenForcingRefresh:NO completion:^(NSString * _Nullable idToken, NSError * _Nullable error) {
    completion(idToken, error);
  }];
}

@end
