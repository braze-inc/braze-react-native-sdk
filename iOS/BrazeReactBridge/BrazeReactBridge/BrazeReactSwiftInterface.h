#import <Foundation/Foundation.h>
#import <BrazeKit/BrazeKit-Swift.h>

// Declarations of the Swift classes this Objective-C code calls. Swift Package Manager cannot
// generate a Swift header for an Objective-C target that its Swift target depends on, so the
// classes are declared here and resolved by the linker. Keep them in sync with the Swift sources.
// This header must stay private so Swift never imports it next to the Swift definitions.

NS_ASSUME_NONNULL_BEGIN

@interface BrazeReactInitializer : NSObject
@property (class, nonatomic, copy, nullable) void (^configureClosure)(BRZConfiguration *);
@property (class, nonatomic, copy, nullable) void (^postInitializationClosure)(Braze *);
@end

@class BrazeUIHandler;

@interface EventSubscriptionHandler : NSObject
- (instancetype)initWithBraze:(nullable Braze *)braze
                    uiHandler:(BrazeUIHandler *)uiHandler
                    eventSink:(void (^)(NSString *eventName, id payload))eventSink;
- (void)startObserving:(NSString *)eventName;
- (void)stopObserving:(NSString *)eventName;
- (void)configureInAppMessageHandling:(BOOL)useBrazeUI;
- (void)detachFromBraze;
- (void)attachToBraze:(nullable Braze *)braze;
- (void)invalidate;
@end

@interface BrazeReactEventNames : NSObject
+ (NSString *)contentCardsUpdated;
+ (NSString *)bannerCardsUpdated;
+ (NSString *)featureFlagsUpdated;
+ (NSString *)sdkAuthenticationError;
+ (NSString *)inAppMessageReceived;
+ (NSString *)pushNotificationEvent;
@end

@interface BrazeReactPushLogout : NSObject
+ (void)unregisterPush:(nullable Braze *)braze completion:(void (^)(NSError *_Nullable))completion;
+ (void)logout:(nullable Braze *)braze completion:(void (^)(NSError *_Nullable))completion;
@end

NS_ASSUME_NONNULL_END
