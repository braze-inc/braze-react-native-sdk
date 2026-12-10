import BrazeKit
import Foundation

/// Event names surfaced to the JavaScript layer.
enum BrazeReactEventType: String, CaseIterable {
  case contentCardsUpdated
  case bannerCardsUpdated
  case featureFlagsUpdated
  case sdkAuthenticationError
  case inAppMessageReceived
  case pushNotificationEvent
}

/// Makes the canonical Swift event names available to the Objective-C bridge.
@objc(BrazeReactEventNames)
public final class BrazeReactEventNames: NSObject {
  @objc public static func contentCardsUpdated() -> String { BrazeReactEventType.contentCardsUpdated.rawValue }
  @objc public static func bannerCardsUpdated() -> String { BrazeReactEventType.bannerCardsUpdated.rawValue }
  @objc public static func featureFlagsUpdated() -> String { BrazeReactEventType.featureFlagsUpdated.rawValue }
  @objc public static func sdkAuthenticationError() -> String { BrazeReactEventType.sdkAuthenticationError.rawValue }
  @objc public static func inAppMessageReceived() -> String { BrazeReactEventType.inAppMessageReceived.rawValue }
  @objc public static func pushNotificationEvent() -> String { BrazeReactEventType.pushNotificationEvent.rawValue }
}

internal struct BrazeEventSubscriptions {
  typealias Cancellation = () -> Void
  typealias ContentCardsSubscriber =
    (Braze, @escaping ([Braze.ContentCard]) -> Void) -> Cancellation
  typealias BannersSubscriber =
    (Braze, @escaping ([String: Braze.Banner]) -> Void) -> Cancellation
  typealias FeatureFlagsSubscriber =
    (Braze, @escaping ([Braze.FeatureFlag]) -> Void) -> Cancellation
  typealias PushNotificationsSubscriber =
    (Braze, @escaping (Braze.Notifications.Payload) -> Void) -> Cancellation

  let contentCards: ContentCardsSubscriber
  let banners: BannersSubscriber
  let featureFlags: FeatureFlagsSubscriber
  let pushNotifications: PushNotificationsSubscriber

  static let live = Self(
    contentCards: { braze, callback in
      let subscription = braze.contentCards.subscribeToUpdates(callback)
      return { subscription.cancel() }
    },
    banners: { braze, callback in
      let subscription = braze.banners.subscribeToUpdates(callback)
      return { subscription.cancel() }
    },
    featureFlags: { braze, callback in
      let subscription = braze.featureFlags.subscribeToUpdates(callback)
      return { subscription.cancel() }
    },
    pushNotifications: { braze, callback in
      let subscription = braze.notifications.subscribeToUpdates(callback)
      return { subscription.cancel() }
    }
  )
}
