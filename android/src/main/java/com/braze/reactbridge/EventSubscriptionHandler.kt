package com.braze.reactbridge

import androidx.annotation.VisibleForTesting
import com.braze.Braze
import com.braze.events.BrazeSdkAuthenticationErrorEvent
import com.braze.events.IEventSubscriber
import com.braze.models.inappmessage.IInAppMessage
import com.braze.reactbridge.util.getMutableArray
import com.braze.reactbridge.util.getMutableMap
import com.braze.support.BrazeLogger.Priority.V
import com.braze.support.BrazeLogger.brazelog
import com.braze.ui.inappmessage.BrazeInAppMessageManager
import com.braze.ui.inappmessage.InAppMessageOperation
import com.braze.ui.inappmessage.listeners.DefaultInAppMessageManagerListener
import com.braze.ui.inappmessage.listeners.IInAppMessageManagerListener
import com.facebook.react.bridge.ReadableArray
import com.facebook.react.bridge.ReadableMap
import java.util.concurrent.atomic.AtomicBoolean

interface BrazeEventEmitter {
    fun emitContentCardsUpdated(payload: ReadableMap)
    fun emitBannerCardsUpdated(payload: ReadableMap)
    fun emitFeatureFlagsUpdated(payload: ReadableArray)
    fun emitSdkAuthenticationError(payload: ReadableMap)
    fun emitInAppMessageReceived(payload: ReadableMap)
    fun emitPushNotificationEvent(payload: ReadableMap)
}

/**
 * Coordinator managing event listener reference counts, Braze SDK event subscriptions,
 * SDK re-initialization rebinding, and in-app message manager listener installation.
 *
 * Content Cards, Banners, Feature Flags and SDK authentication error events are subscribed for the
 * whole lifetime of the Braze instance, as they were before the New Architecture event emitters:
 * a JavaScript listener added later does not receive updates the SDK published while none existed.
 * Push notification and in-app message events are subscribed only while a listener is added.
 *
 * Like the legacy bridge, the in-app message manager listener is only ever installed, never removed:
 * it stays after the last JavaScript listener is removed, after SDK re-initialization and after the
 * module is invalidated, until `subscribeToInAppMessage` or a later observer replaces it.
 */
@Suppress("TooManyFunctions")
class EventSubscriptionHandler internal constructor(
    private val brazeProvider: () -> Braze?,
    private val canEmitEvents: () -> Boolean = { true },
    private val eventEmitter: BrazeEventEmitter? = null,
) {
    constructor(
        braze: Braze?,
        canEmitEvents: () -> Boolean = { true },
        eventEmitter: BrazeEventEmitter? = null,
    ) : this(
        brazeProvider = { braze },
        canEmitEvents = canEmitEvents,
        eventEmitter = eventEmitter,
    )

    private val lock = Any()
    // Listener count per event. An entry exists only while its count is positive.
    private val _observedEventCounts = mutableMapOf<BrazeReactEventType, Int>()
    private val subscriptions = mutableMapOf<BrazeReactEventType, () -> Unit>()
    private var braze: Braze? = null
    private var isDetached = false
    private var isInAppMessageHandlingConfigured = false
    private var inAppMessageManagerListener: IInAppMessageManagerListener? = null

    private val inAppMessageManager: BrazeInAppMessageManager
        get() = BrazeInAppMessageManager.getInstance()

    @VisibleForTesting
    internal var inAppMessageDisplayOperation: InAppMessageOperation = InAppMessageOperation.DISPLAY_NOW
        private set

    init {
        synchronized(lock) { subscribeAlwaysOnEvents() }
    }

    fun startObserving(eventName: String) {
        val eventType = BrazeReactEventType.fromEventName(eventName) ?: return
        synchronized(lock) {
            val count = (_observedEventCounts[eventType] ?: 0) + 1
            _observedEventCounts[eventType] = count
            if (count == 1 && eventType !in ALWAYS_ON_EVENT_TYPES) {
                subscribe(eventType)
            }
        }
    }

    fun stopObserving(eventName: String) {
        val eventType = BrazeReactEventType.fromEventName(eventName) ?: return
        synchronized(lock) {
            val count = _observedEventCounts[eventType] ?: return
            if (count > 1) {
                _observedEventCounts[eventType] = count - 1
            } else {
                _observedEventCounts.remove(eventType)
                if (eventType !in ALWAYS_ON_EVENT_TYPES) {
                    unsubscribe(eventType)
                }
            }
        }
    }

    fun configureInAppMessageHandling(useBrazeUI: Boolean) = synchronized(lock) {
        isInAppMessageHandlingConfigured = true
        inAppMessageDisplayOperation = if (useBrazeUI) {
            InAppMessageOperation.DISPLAY_NOW
        } else {
            InAppMessageOperation.DISPLAY_LATER
        }
        if (resolveBraze() != null) {
            setBridgeInAppMessageListener()
        }
    }

    /** Whether a native Braze subscription is currently registered for [eventName]. */
    @VisibleForTesting
    internal fun hasNativeSubscription(eventName: String): Boolean = synchronized(lock) {
        val eventType = BrazeReactEventType.fromEventName(eventName) ?: return false
        eventType in subscriptions
    }

    fun detachFromBraze() = synchronized(lock) {
        cancelNativeSubscriptions()
        braze = null
        isDetached = true
    }

    fun attachToBraze(braze: Braze?) = synchronized(lock) {
        if (this.braze !== braze) {
            cancelNativeSubscriptions()
        }
        this.braze = braze
        this.isDetached = braze == null
        if (braze != null) {
            applyConfiguredInAppMessageHandling()
            subscribeAlwaysOnEvents()
            BrazeReactEventType.entries
                .filter { it in _observedEventCounts && it !in ALWAYS_ON_EVENT_TYPES }
                .forEach(::subscribe)
        }
    }

    fun invalidate() = synchronized(lock) {
        _observedEventCounts.clear()
        isInAppMessageHandlingConfigured = false
        detachFromBraze()
    }

    private inline fun emitIfActive(emit: (BrazeEventEmitter) -> Unit) {
        if (canEmitEvents()) {
            eventEmitter?.let(emit)
        }
    }

    private fun resolveBraze(): Braze? {
        if (braze != null || isDetached) {
            return braze
        }
        return brazeProvider()?.also { braze = it }
    }

    private inline fun <reified T> Braze.subscribeEvent(
        eventType: BrazeReactEventType,
        register: (IEventSubscriber<T>) -> Unit,
        crossinline onEvent: (BrazeEventEmitter, T) -> Unit,
    ) {
        val isActive = AtomicBoolean(true)
        val subscriber = IEventSubscriber<T> { event ->
            if (isActive.get()) {
                emitIfActive { emitter -> onEvent(emitter, event) }
            }
        }
        subscriptions.remove(eventType)?.invoke()
        subscriptions[eventType] = {
            if (isActive.getAndSet(false)) {
                removeSingleSubscription(subscriber, T::class.java)
            }
        }
        register(subscriber)
    }

    private fun canUseBridgeInAppMessageListener(): Boolean {
        val current = inAppMessageManager.inAppMessageManagerListener
        // Matches the legacy bridge: any DefaultInAppMessageManagerListener (including subclasses and the
        // bridge's own listener) may be replaced.
        return current is DefaultInAppMessageManagerListener
    }

    private fun setBridgeInAppMessageListener() {
        val existing = inAppMessageManagerListener
        if (existing != null && inAppMessageManager.inAppMessageManagerListener === existing) {
            return
        }
        BridgeInAppMessageManagerListener().also {
            inAppMessageManagerListener = it
            inAppMessageManager.setCustomInAppMessageManagerListener(it)
        }
    }

    private fun applyConfiguredInAppMessageHandling() {
        if (!isInAppMessageHandlingConfigured || resolveBraze() == null) return
        // Matches the legacy bridge: manual handling (anything but DISPLAY_NOW) always re-installs the listener.
        if (inAppMessageDisplayOperation != InAppMessageOperation.DISPLAY_NOW) {
            setBridgeInAppMessageListener()
        }
    }

    private fun subscribeAlwaysOnEvents() {
        ALWAYS_ON_EVENT_TYPES.forEach(::subscribe)
    }

    private fun subscribe(eventType: BrazeReactEventType) {
        val b = resolveBraze() ?: return
        when (eventType) {
            BrazeReactEventType.CONTENT_CARDS_UPDATED ->
                b.subscribeEvent(eventType, b::subscribeToContentCardsUpdates) { emitter, event ->
                    val data = getMutableMap()
                    data.putArray("cards", mapContentCards(event.allCards))
                    emitter.emitContentCardsUpdated(data)
                }

            BrazeReactEventType.BANNER_CARDS_UPDATED ->
                b.subscribeEvent(eventType, b::subscribeToBannersUpdates) { emitter, event ->
                    val data = getMutableMap()
                    data.putArray("banners", mapBanners(event.banners))
                    emitter.emitBannerCardsUpdated(data)
                }

            BrazeReactEventType.FEATURE_FLAGS_UPDATED ->
                b.subscribeEvent(eventType, b::subscribeToFeatureFlagsUpdates) { emitter, event ->
                    val data = getMutableArray()
                    for (flag in event.featureFlags) data.pushMap(convertFeatureFlag(flag))
                    emitter.emitFeatureFlagsUpdated(data)
                }

            BrazeReactEventType.SDK_AUTHENTICATION_ERROR ->
                b.subscribeEvent(eventType, b::subscribeToSdkAuthenticationFailures) { emitter, err ->
                    emitter.emitSdkAuthenticationError(mapSdkAuthenticationError(err))
                }

            BrazeReactEventType.IN_APP_MESSAGE_RECEIVED ->
                if (canUseBridgeInAppMessageListener()) setBridgeInAppMessageListener()

            BrazeReactEventType.PUSH_NOTIFICATION_EVENT -> {
                brazelog(V) { "subscribeToPushNotificationEvents called" }
                b.subscribeEvent(eventType, b::subscribeToPushNotificationEvents) { emitter, event ->
                    val payloadType = PushPayloadMapper.getPushEventType(event.eventType) ?: return@subscribeEvent
                    val data = PushPayloadMapper.createPushNotificationMap(event.notificationPayload, payloadType)
                    brazelog { "Sending push notification event with data $data" }
                    emitter.emitPushNotificationEvent(data)
                }
            }
        }
    }

    private fun unsubscribe(eventType: BrazeReactEventType) {
        subscriptions.remove(eventType)?.invoke()
    }

    private fun cancelNativeSubscriptions() {
        BrazeReactEventType.entries.forEach(::unsubscribe)
    }

    private inner class BridgeInAppMessageManagerListener : DefaultInAppMessageManagerListener() {
        override fun beforeInAppMessageDisplayed(inAppMessage: IInAppMessage): InAppMessageOperation {
            val (shouldEmit, operation) = synchronized(lock) {
                val observing = BrazeReactEventType.IN_APP_MESSAGE_RECEIVED in _observedEventCounts
                observing to inAppMessageDisplayOperation
            }
            if (shouldEmit) {
                emitIfActive { emitter ->
                    emitter.emitInAppMessageReceived(
                        getMutableMap().apply { putMap("inAppMessage", mapInAppMessage(inAppMessage)) },
                    )
                }
            }
            return operation
        }
    }
}

/**
 * Builds the SDK authentication error payload shared by all emission paths.
 * Fields the SDK did not provide are omitted instead of sent as null.
 */
internal fun mapSdkAuthenticationError(error: BrazeSdkAuthenticationErrorEvent): ReadableMap =
    getMutableMap().apply {
        putInt("error_code", error.errorCode)
        error.userId?.let { putString("user_id", it) }
        error.signature?.let { putString("original_signature", it) }
        error.errorReason?.let { putString("reason", it) }
    }

/** Events subscribed for the lifetime of the Braze instance, regardless of JavaScript listeners. */
private val ALWAYS_ON_EVENT_TYPES = setOf(
    BrazeReactEventType.CONTENT_CARDS_UPDATED,
    BrazeReactEventType.BANNER_CARDS_UPDATED,
    BrazeReactEventType.FEATURE_FLAGS_UPDATED,
    BrazeReactEventType.SDK_AUTHENTICATION_ERROR,
)

internal enum class BrazeReactEventType(val eventName: String) {
    CONTENT_CARDS_UPDATED("contentCardsUpdated"),
    BANNER_CARDS_UPDATED("bannerCardsUpdated"),
    FEATURE_FLAGS_UPDATED("featureFlagsUpdated"),
    SDK_AUTHENTICATION_ERROR("sdkAuthenticationError"),
    IN_APP_MESSAGE_RECEIVED("inAppMessageReceived"),
    PUSH_NOTIFICATION_EVENT("pushNotificationEvent"),
    ;

    companion object {
        fun fromEventName(eventName: String): BrazeReactEventType? =
            entries.firstOrNull { it.eventName == eventName }
    }
}
