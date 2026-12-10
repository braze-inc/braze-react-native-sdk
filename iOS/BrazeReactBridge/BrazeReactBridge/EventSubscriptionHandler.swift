import BrazeKit
import BrazeUI
import Foundation

#if canImport(BrazeReactBridgeObjC)
import BrazeReactBridgeObjC
#endif

/// RN-agnostic coordinator managing event listener reference counts, Braze SDK subscriptions,
/// SDK re-initialization rebinding, and in-app message presenter delegate lifecycle.
@objc(EventSubscriptionHandler)
public final class EventSubscriptionHandler: NSObject, BrazeSDKAuthDelegate {

  private var braze: Braze?
  private let uiHandler: BrazeUIHandler
  private let eventSink: (String, Any) -> Void
  private let eventSubscriptions: BrazeEventSubscriptions

  /// Listener count per event. An entry exists only while its count is positive.
  private var observedEventCounts: [BrazeReactEventType: Int] = [:]
  private var useBrazeUIForInAppMessageHandling: Bool?
  private var subscriptions: [BrazeReactEventType: BrazeEventSubscriptions.Cancellation] = [:]

  @objc public convenience init(
    braze: Braze?,
    uiHandler: BrazeUIHandler,
    eventSink: @escaping (String, Any) -> Void
  ) {
    self.init(
      braze: braze,
      uiHandler: uiHandler,
      eventSubscriptions: .live,
      eventSink: eventSink
    )
  }

  init(
    braze: Braze?,
    uiHandler: BrazeUIHandler,
    eventSubscriptions: BrazeEventSubscriptions,
    eventSink: @escaping (String, Any) -> Void
  ) {
    self.braze = braze
    self.uiHandler = uiHandler
    self.eventSubscriptions = eventSubscriptions
    self.eventSink = eventSink
    super.init()
  }

  // MARK: - Event Observation Lifecycle

  @objc public func startObserving(_ eventName: String) {
    guard let eventType = BrazeReactEventType(rawValue: eventName) else { return }
    observedEventCounts[eventType, default: 0] += 1
    if observedEventCounts[eventType] == 1 {
      subscribe(to: eventType)
    }
  }

  @objc public func stopObserving(_ eventName: String) {
    guard
      let eventType = BrazeReactEventType(rawValue: eventName),
      let count = observedEventCounts[eventType]
    else { return }
    if count > 1 {
      observedEventCounts[eventType] = count - 1
    } else {
      observedEventCounts.removeValue(forKey: eventType)
      unsubscribe(from: eventType)
    }
  }

  @objc public func configureInAppMessageHandling(_ useBrazeUI: Bool) {
    useBrazeUIForInAppMessageHandling = useBrazeUI
    applyConfiguredInAppMessageHandling()
  }

  @objc public func detachFromBraze() {
    cancelNativeSubscriptions()
    braze = nil
  }

  @objc(attachToBraze:)
  public func attach(to braze: Braze?) {
    if self.braze !== braze {
      cancelNativeSubscriptions()
    }
    self.braze = braze
    guard braze != nil else { return }
    applyConfiguredInAppMessageHandling()
    for eventType in BrazeReactEventType.allCases where observedEventCounts[eventType] != nil {
      subscribe(to: eventType)
    }
  }

  @objc public func invalidate() {
    observedEventCounts.removeAll()
    onMainThread {
      if uiHandler.inAppMessagePresenterOwner === self {
        uiHandler.showInAppMessagesAutomaticallyInDefaultDelegate = true
      }
      releaseInAppMessagePresenterIfOwned()
    }
    useBrazeUIForInAppMessageHandling = nil
    detachFromBraze()
  }

  // MARK: - BrazeSDKAuthDelegate

  @MainActor
  public func braze(_ braze: Braze, sdkAuthenticationFailedWithError error: Braze.SDKAuthenticationError) {
    handleSDKAuthenticationError(
      code: error.code,
      reason: error.reason,
      userId: error.userId,
      signature: error.signature
    )
  }

  // MARK: - Internal / Private Helpers

  private func emit(_ eventType: BrazeReactEventType, _ payload: Any) {
    eventSink(eventType.rawValue, payload)
  }

  func handleSDKAuthenticationError(
    code: Int,
    reason: String?,
    userId: String?,
    signature: String?
  ) {
    var payload: [String: Any] = ["error_code": code]
    if let userId { payload["user_id"] = userId }
    if let signature { payload["original_signature"] = signature }
    if let reason { payload["reason"] = reason }
    emit(.sdkAuthenticationError, payload)
  }

  func handleContentCardsUpdate(_ cards: [Braze.ContentCard]) {
    emit(.contentCardsUpdated, ["cards": BrazeReactDataTranslator.formatContentCards(cards.map(Braze.ContentCardRaw.init))])
  }

  func handleBannersUpdate(_ banners: [String: Braze.Banner]) {
    emit(.bannerCardsUpdated, ["banners": banners.values.map(BrazeReactDataTranslator.formatBanner)])
  }

  func handleFeatureFlagsUpdate(_ featureFlags: [Braze.FeatureFlag]) {
    emit(.featureFlagsUpdated, BrazeReactDataTranslator.formatFeatureFlags(featureFlags))
  }

  func handlePushNotification(_ payload: Braze.Notifications.Payload) {
    emit(.pushNotificationEvent, BrazeReactDataTranslator.formatPushNotification(payload))
  }

  static func inAppMessageUI(for braze: Braze?) -> BrazeInAppMessageUI? {
    (braze?.inAppMessagePresenter as? BrazeInAppMessageUI)
      ?? (braze?.value(forKey: "inAppMessagePresenter") as? BrazeInAppMessageUI)
  }

  private func setSubscription(
    for eventType: BrazeReactEventType,
    _ make: () -> BrazeEventSubscriptions.Cancellation
  ) {
    subscriptions.removeValue(forKey: eventType)?()
    subscriptions[eventType] = make()
  }

  private func subscribe<Event>(
    to eventType: BrazeReactEventType,
    using subscriber: (Braze, @escaping (Event) -> Void) -> BrazeEventSubscriptions.Cancellation,
    handler: @escaping (EventSubscriptionHandler, Event) -> Void
  ) {
    guard let braze else { return }
    setSubscription(for: eventType) {
      subscriber(braze) { [weak self] event in
        guard let self else { return }
        handler(self, event)
      }
    }
  }

  /// The in-app message presenter delegate is main-thread state, so every read and write goes through here.
  private func onMainThread<Result>(_ work: () -> Result) -> Result {
    Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
  }

  private func canUseDefaultInAppMessageDelegate(for braze: Braze?) -> Bool {
    onMainThread {
      guard uiHandler.canSetDefault(inAppMessagePresenterDelegate: braze) else { return false }
      guard let ui = Self.inAppMessageUI(for: braze) else { return true }
      return MainActor.assumeIsolated {
        ui.delegate == nil || (ui.value(forKey: "delegate") as AnyObject?) === self.uiHandler
      }
    }
  }

  private func applyConfiguredInAppMessageHandling() {
    guard let useBrazeUIForInAppMessageHandling else { return }
    onMainThread {
      guard useDefaultInAppMessagePresenterIfAvailable() else { return }
      uiHandler.showInAppMessagesAutomaticallyInDefaultDelegate = useBrazeUIForInAppMessageHandling
    }
  }

  private func installInAppMessageCallback() {
    uiHandler.inAppMessageCallbackOwner = self
    uiHandler.onInAppMessageReceived = { [weak self] in self?.emit(.inAppMessageReceived, $0) }
  }

  private func releaseInAppMessageCallbackIfOwned() {
    guard uiHandler.inAppMessageCallbackOwner === self else { return }
    uiHandler.onInAppMessageReceived = nil
    uiHandler.inAppMessageCallbackOwner = nil
  }

  @discardableResult
  private func useDefaultInAppMessagePresenterIfAvailable() -> Bool {
    onMainThread {
      guard canUseDefaultInAppMessageDelegate(for: braze) else { return false }
      uiHandler.inAppMessagePresenterOwner = self
      uiHandler.useDefaultPresenterDelegate(braze)
      return true
    }
  }

  private func releaseInAppMessagePresenterIfOwned() {
    onMainThread {
      guard uiHandler.inAppMessagePresenterOwner === self else { return }
      uiHandler.deinitPresenterDelegate(braze)
      uiHandler.inAppMessagePresenterOwner = nil
    }
  }

  private func subscribe(to eventType: BrazeReactEventType) {
    guard let braze else { return }
    switch eventType {
    case .contentCardsUpdated:
      subscribe(to: eventType, using: eventSubscriptions.contentCards) { $0.handleContentCardsUpdate($1) }
    case .bannerCardsUpdated:
      subscribe(to: eventType, using: eventSubscriptions.banners) { $0.handleBannersUpdate($1) }
    case .featureFlagsUpdated:
      subscribe(to: eventType, using: eventSubscriptions.featureFlags) { $0.handleFeatureFlagsUpdate($1) }
    case .sdkAuthenticationError:
      if braze.sdkAuthDelegate == nil || braze.sdkAuthDelegate is EventSubscriptionHandler {
        braze.sdkAuthDelegate = self
      }
    case .inAppMessageReceived:
      installInAppMessageCallback()
      useDefaultInAppMessagePresenterIfAvailable()
    case .pushNotificationEvent:
      subscribe(to: eventType, using: eventSubscriptions.pushNotifications) { $0.handlePushNotification($1) }
    }
  }

  private func unsubscribe(from eventType: BrazeReactEventType) {
    switch eventType {
    case .contentCardsUpdated, .bannerCardsUpdated, .featureFlagsUpdated, .pushNotificationEvent:
      subscriptions.removeValue(forKey: eventType)?()
    case .sdkAuthenticationError:
      if braze?.sdkAuthDelegate === self {
        braze?.sdkAuthDelegate = nil
      }
    case .inAppMessageReceived:
      releaseInAppMessageCallbackIfOwned()
      if useBrazeUIForInAppMessageHandling == nil {
        releaseInAppMessagePresenterIfOwned()
      }
    }
  }

  private func cancelNativeSubscriptions() {
    BrazeReactEventType.allCases.forEach(unsubscribe)
    releaseInAppMessagePresenterIfOwned()
  }
}
