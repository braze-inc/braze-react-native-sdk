#import "BrazeUIHandler.h"
#import "BrazeReactUtils.h"
#import "BrazeReactDataTranslator.h"

@import BrazeKit;
@import BrazeUI;

@interface BrazeUIHandler () <BrazeInAppMessageUIDelegate, BrazeContentCardUIViewControllerDelegate>

@property (nonatomic) BOOL dismissFeedOnContentCardClick;

@end

@implementation BrazeUIHandler

- (instancetype)init {
  if (self = [super init]) {
    self.showInAppMessagesAutomaticallyInDefaultDelegate = YES;
  }
  return self;
}

/// Returns NO if `braze` is nil or has an `inAppMessagePresenter` with a custom (non-`self`) delegate already set. Otherwise, returns YES.
- (BOOL)canSetDefaultInAppMessagePresenterDelegate:(nullable Braze *)braze {
  if (braze == nil) {
    return NO;
  }
  BrazeInAppMessageUI *inAppMessageUI = (BrazeInAppMessageUI *)braze.inAppMessagePresenter;
  if ([inAppMessageUI respondsToSelector:@selector(delegate)]) {
    return inAppMessageUI.delegate == nil || inAppMessageUI.delegate == self;
  } else {
    return NO;
  }
}

- (void)setDefaultInAppMessagePresenter:(nullable Braze *)braze {
  if (braze == nil) {
    return;
  }
  BrazeInAppMessageUI *inAppMessageUI = [[BrazeInAppMessageUI alloc] init];
  braze.inAppMessagePresenter = inAppMessageUI;
}

- (void)useDefaultPresenterDelegate:(nullable Braze *)braze {
  if (braze == nil) {
    return;
  }
  if (!braze.inAppMessagePresenter) {
    [self setDefaultInAppMessagePresenter:braze];
  }
  ((BrazeInAppMessageUI *)braze.inAppMessagePresenter).delegate = self;
}

- (void)deinitPresenterDelegate:(nullable Braze *)braze {
  if (braze == nil) {
    return;
  }
  BrazeInAppMessageUI *inAppMessageUI = (BrazeInAppMessageUI *)braze.inAppMessagePresenter;
  if ([inAppMessageUI respondsToSelector:@selector(delegate)] && inAppMessageUI.delegate == self) {
    inAppMessageUI.delegate = nil;
  }
}

- (void)launchContentCards:(nullable Braze *)braze dismissAutomatically:(BOOL)dismissAutomatically {
  if (braze == nil) {
    return;
  }
  UIWindow * _Nullable keyWindow = [[UIApplication sharedApplication] keyWindow];

  // Fallback for iOS 13+ where keyWindow is deprecated
  if (keyWindow == nil && [[UIApplication sharedApplication] respondsToSelector:@selector(connectedScenes)]) {
    UIWindowScene *scene = (UIWindowScene *)[[UIApplication sharedApplication].connectedScenes anyObject];
    keyWindow = scene.windows.firstObject;
  }

  UIViewController * _Nullable mainViewController = keyWindow.rootViewController;
  if (mainViewController == nil) {
    NSLog(@"Unable to find root view controller for content cards");
    return;
  }

  self.dismissFeedOnContentCardClick = dismissAutomatically;

  if (![mainViewController.presentedViewController isKindOfClass:[BRZContentCardUIModalViewController class]]) {
    BRZContentCardUIModalViewController *contentCardsModal = [[BRZContentCardUIModalViewController alloc] initWithBraze:braze];
    contentCardsModal.navigationItem.title = @"Content Cards";
    contentCardsModal.viewController.delegate = self;

    [mainViewController presentViewController:contentCardsModal animated:YES completion:nil];
  }
}

- (void)dismissInAppMessage:(nullable Braze *)braze {
  if (braze == nil) {
    return;
  }
  BrazeInAppMessageUI *inAppMessageUI = (BrazeInAppMessageUI *)braze.inAppMessagePresenter;
  if ([inAppMessageUI respondsToSelector:@selector(dismiss)]) {
    [inAppMessageUI dismiss];
  }
}

#pragma mark - `BrazeInAppMessageUIDelegate`

- (enum BRZInAppMessageUIDisplayChoice)inAppMessage:(BrazeInAppMessageUI *)ui
                            displayChoiceForMessage:(BRZInAppMessageRaw *)message {
  NSDictionary * _Nullable eventData = [BrazeReactDataTranslator formatInAppMessage:message];
  BrazeInAppMessageCallback onInAppMessageReceived = self.onInAppMessageReceived;
  if (eventData == nil || [eventData count] == 0) {
    NSLog(@"Received malformed in-app message in iOS layer. Not sending to JS layer.");
  } else if (onInAppMessageReceived != nil) {
    // Send valid message to JavaScript layer
    onInAppMessageReceived(eventData);
  }

  return self.showInAppMessagesAutomaticallyInDefaultDelegate
    ? BRZInAppMessageUIDisplayChoiceNow
    : BRZInAppMessageUIDisplayChoiceDiscard;
}

#pragma mark - `BrazeContentCardUIViewControllerDelegate`

- (BOOL)contentCardController:(BRZContentCardUIViewController *)controller
                shouldProcess:(NSURL *)url
                         card:(BRZContentCardRaw *)card {
  // In-app web view presentation requires the base modal to be available, so we don't want to dismiss it here.
  BOOL isSchemeBased = ![url.scheme isEqual:@"https"] && ![url.scheme isEqual:@"http"];
  if (!card.useWebView && self.dismissFeedOnContentCardClick && isSchemeBased) {
    [controller dismissViewControllerAnimated:YES completion:nil];
  }
  return YES;
}

@end
