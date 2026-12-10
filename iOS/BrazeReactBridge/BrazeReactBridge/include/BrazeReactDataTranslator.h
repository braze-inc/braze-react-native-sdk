#import <Foundation/Foundation.h>
#import <BrazeKit/BrazeKit-Swift.h>

NS_ASSUME_NONNULL_BEGIN

@interface BrazeReactDataTranslator : NSObject

/**
 * Formats the in-app message into a JavaScript-readable object.
 * @param message The raw in-app message object to format
 * @return A formatted dictionary, or nil if the message is invalid
 */
+ (nullable NSDictionary *)formatInAppMessage:(nullable BRZInAppMessageRaw *)message;

+ (NSArray<NSDictionary<NSString *, id> *> *)formatContentCards:(nullable NSArray *)cards;
+ (NSDictionary<NSString *, id> *)formatBanner:(id)banner;
+ (NSArray<NSDictionary<NSString *, id> *> *)formatFeatureFlags:(nullable NSArray *)featureFlags;
+ (NSDictionary<NSString *, id> *)formatPushNotification:(id)payload;

/**
 * Formats the push notification payload into a JavaScript-readable object.
 * @param payload The push notification payload to format
 * @param urlOverride Optional url to use instead of the payload's url context, such as the `ab_uri` of the push that launched the app.
 * @return A formatted dictionary with payload_type, url, title, body, and other fields
 */
+ (NSDictionary *)formatPushPayload:(BRZNotificationsPayload *)payload
                    withUrlOverride:(nullable NSString *)urlOverride;

/**
 * Converts dictionary keys from snake_case to camelCase with optional special cases.
 * @param original The original dictionary with snake_case keys
 * @param keysToPreserve Optional array of keys that should not be converted
 * @param specialCases Optional dictionary mapping snake_case keys to custom camelCase values
 * @return A new dictionary with converted keys
 */
+ (NSDictionary *)formatToCamelCase:(NSDictionary *)original
                     keysToPreserve:(nullable NSArray<NSString *> *)keysToPreserve
                       specialCases:(nullable NSDictionary<NSString *, NSString *> *)specialCases;

@end

NS_ASSUME_NONNULL_END
