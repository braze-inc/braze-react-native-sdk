#import <BrazeKit/BrazeKit-Swift.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^BrazeInAppMessageCallback)(NSDictionary *eventData);

@interface BrazeUIHandler : NSObject

/// Determines if the default in-app message UI should display an incoming message.
/// If set to `NO`, the default `BrazeInAppMessageUIDelegate` will use the `.discard` option for displaying messages.
/// If set to `YES`, the delegate will use `.now` to display messages.
@property (nonatomic) BOOL showInAppMessagesAutomaticallyInDefaultDelegate;

@property (nullable, nonatomic, copy) BrazeInAppMessageCallback onInAppMessageReceived;

/// Tracks which event subscription handler last installed the callback and presenter configuration.
/// These weak references prevent stale handlers from clearing state installed by their replacement.
@property (nullable, nonatomic, weak) id inAppMessageCallbackOwner;
@property (nullable, nonatomic, weak) id inAppMessagePresenterOwner;

- (BOOL)canSetDefaultInAppMessagePresenterDelegate:(nullable Braze *)braze;
- (void)setDefaultInAppMessagePresenter:(nullable Braze *)braze;
- (void)useDefaultPresenterDelegate:(nullable Braze *)braze;
- (void)deinitPresenterDelegate:(nullable Braze *)braze;
- (void)dismissInAppMessage:(nullable Braze *)braze;
- (void)launchContentCards:(nullable Braze *)braze dismissAutomatically:(BOOL)dismissAutomatically;

@end

NS_ASSUME_NONNULL_END
