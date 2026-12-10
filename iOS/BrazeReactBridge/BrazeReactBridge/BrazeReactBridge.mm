#import "BrazeReactBridge.h"
#import "BrazeReactDataTranslator.h"
#import <React/RCTInvalidating.h>
#import <React/RCTLog.h>
#import <React/RCTConvert.h>
#import <React/RCTBundleURLProvider.h>
#import <UserNotifications/UserNotifications.h>

#import "BrazeReactUtils.h"
#import "BrazeUIHandler.h"

#import "BrazeReactSwiftInterface.h"

#import <BrazeReactModuleSpec/BrazeReactModuleSpec.h>
#include <mutex>

@interface BrazeReactBridge () <NativeBrazeReactModuleSpec, RCTInvalidating>

@property (strong, nonatomic) BrazeUIHandler *uiHandler;
@property (strong, nonatomic) EventSubscriptionHandler *eventSubscriptionHandler;

@end

static Braze *braze;
static __weak BrazeReactBridge *currentBridgeInstance;

@implementation BrazeReactBridge {
  NativeBrazeReactModuleSpecBase *_eventEmitter;
  // The generated emitter copies its callback without synchronization. Braze delivers events from its own queues,
  // so installing the callback and emitting must not overlap.
  std::mutex _eventEmitterMutex;
}

#pragma mark - Setup

- (instancetype)init {
  if (self = [super init]) {
    if (currentBridgeInstance != self) {
      [currentBridgeInstance invalidate];
    }
    currentBridgeInstance = self;
    _eventEmitter = [NativeBrazeReactModuleSpecBase new];
    _uiHandler = [[BrazeUIHandler alloc] init];
    __weak BrazeReactBridge *weakSelf = self;
    _eventSubscriptionHandler = [[EventSubscriptionHandler alloc]
        initWithBraze:braze
            uiHandler:_uiHandler
            eventSink:^(NSString *eventName, id payload) {
              [weakSelf emitEventWithName:eventName payload:payload];
            }];
  }
  return self;
}

- (void)invalidate {
  [self.eventSubscriptionHandler invalidate];
  {
    std::lock_guard<std::mutex> lock(_eventEmitterMutex);
    _eventEmitter = nil;
  }
  if (currentBridgeInstance == self) {
    currentBridgeInstance = nil;
  }
}

- (void)setEventEmitterCallback:(EventEmitterCallbackWrapper *)eventEmitterCallbackWrapper {
  std::lock_guard<std::mutex> lock(_eventEmitterMutex);
  [_eventEmitter setEventEmitterCallback:eventEmitterCallbackWrapper];
}

- (void)withEventEmitter:(void (^)(NativeBrazeReactModuleSpecBase *eventEmitter))block {
  std::lock_guard<std::mutex> lock(_eventEmitterMutex);
  block(_eventEmitter);
}

- (void)emitEventWithName:(NSString *)eventName payload:(id)payload {
  [self withEventEmitter:^(NativeBrazeReactModuleSpecBase *eventEmitter) {
    if ([eventName isEqualToString:[BrazeReactEventNames contentCardsUpdated]]) {
      [eventEmitter emitOnContentCardsUpdated:payload];
    } else if ([eventName isEqualToString:[BrazeReactEventNames bannerCardsUpdated]]) {
      [eventEmitter emitOnBannerCardsUpdated:payload];
    } else if ([eventName isEqualToString:[BrazeReactEventNames featureFlagsUpdated]]) {
      [eventEmitter emitOnFeatureFlagsUpdated:payload];
    } else if ([eventName isEqualToString:[BrazeReactEventNames sdkAuthenticationError]]) {
      [eventEmitter emitOnSdkAuthenticationError:payload];
    } else if ([eventName isEqualToString:[BrazeReactEventNames inAppMessageReceived]]) {
      [eventEmitter emitOnInAppMessageReceived:payload];
    } else if ([eventName isEqualToString:[BrazeReactEventNames pushNotificationEvent]]) {
      [eventEmitter emitOnPushNotificationEvent:payload];
    }
  }];
}

+ (Braze *)createBrazeInstance:(BRZConfiguration *)configuration {
  [configuration.api addSDKMetadata:@[BRZSDKMetadata.reactnative]];
  [configuration.api addSDKMetadata:@[BRZSDKMetadata.reactnativenewarch]];
  configuration.api.sdkFlavor = BRZSDKFlavorReact;
  Braze *instance = [[Braze alloc] initWithConfiguration:configuration];
  braze = instance;
  [[[BrazeUIHandler alloc] init] setDefaultInAppMessagePresenter:braze];
  [BrazeReactUtils setBraze:braze];
  return instance;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
+ (Braze *)initBraze:(BRZConfiguration *)configuration {
  [currentBridgeInstance.eventSubscriptionHandler detachFromBraze];
  Braze *instance = [self createBrazeInstance:configuration];
  [currentBridgeInstance.eventSubscriptionHandler attachToBraze:instance];
  return instance;
}
#pragma clang diagnostic pop

- (dispatch_queue_t)methodQueue
{
  return dispatch_get_main_queue();
}

+ (BOOL)requiresMainQueueSetup {
  return YES;
}

RCT_EXPORT_MODULE()

- (void)startObserving:(NSString *)eventType {
  [self.eventSubscriptionHandler startObserving:eventType];
}

- (void)stopObserving:(NSString *)eventType {
  [self.eventSubscriptionHandler stopObserving:eventType];
}

- (NSDictionary *)constantsToExport {
  return @{
    @"subscribed":@(BRZUserSubscriptionStateSubscribed),
    @"unsubscribed":@(BRZUserSubscriptionStateUnsubscribed),
    @"optedin":@(BRZUserSubscriptionStateOptedIn)
  };
};

- (BRZUserSubscriptionState)userSubscriptionStateFrom:(NSString *)stateString {
  if ([stateString isEqualToString: @"subscribed"]) {
    return BRZUserSubscriptionStateSubscribed;
  } else if ([stateString isEqualToString:@"unsubscribed"]) {
    return BRZUserSubscriptionStateUnsubscribed;
  } else if ([stateString isEqualToString:@"optedin"]) {
    return BRZUserSubscriptionStateOptedIn;
  } else {
    return BRZUserSubscriptionStateSubscribed;
  }
}

- (void)reportResultWithCallback:(RCTResponseSenderBlock)callback andError:(NSString *)error andResult:(id)result {
  if (callback != nil) {
    if (error != nil) {
      callback(@[error, [NSNull null]]);
    } else {
      callback(@[[NSNull null], (result != nil) ? result : @""]);
    }
  } else {
    RCTLogInfo(@"Warning: BrazeReactBridge callback was null.");
  }
}

#pragma mark - Bridge bindings

- (void)initialize:(NSString *)apiKey endpoint:(NSString *)endpoint {
  RCTLogInfo(@"Initializing the Braze React Native SDK with API key: %@ and endpoint: %@", apiKey, endpoint);

  // Cancel existing subscriptions before tearing down the old instance.
  [self.eventSubscriptionHandler detachFromBraze];

  // Build configuration with the provided API key and endpoint.
  BRZConfiguration *configuration = [[BRZConfiguration alloc] initWithApiKey:apiKey endpoint:endpoint];

  // Apply the stored configuration closure from BrazeReactInitializer.configure(_:postInitialization:).
  if (BrazeReactInitializer.configureClosure) {
    BrazeReactInitializer.configureClosure(configuration);
  }

  // Create the new Braze instance (tears down and replaces the previous one).
  Braze *instance = [BrazeReactBridge createBrazeInstance:configuration];

  // Execute the post-initialization closure before subscribing so any custom
  // delegates configured by the host app take precedence.
  if (BrazeReactInitializer.postInitializationClosure) {
    BrazeReactInitializer.postInitializationClosure(instance);
  }

  [self.eventSubscriptionHandler attachToBraze:instance];
}

// (Deprecated) Returns push deep links from cold app starts.
// For more context see getInitialURL() in index.js
- (void)getInitialURL:(RCTResponseSenderBlock)callback {
  if ([BrazeReactUtils sharedInstance].initialUrlString != nil) {
    [self reportResultWithCallback:callback andError:nil andResult:[BrazeReactUtils sharedInstance].initialUrlString];
  } else {
    [self reportResultWithCallback:callback andError:nil andResult:nil];
  }
}

// Returns push payload from cold app starts.
// For more context see getInitialPushPayload() in index.js.
- (void)getInitialPushPayload:(RCTResponseSenderBlock)callback {
  if ([BrazeReactUtils sharedInstance].initialPushPayload != nil) {
    RCTLogInfo(@"getInitialPushPayload() called with initialPushPayload: %@", [BrazeReactUtils sharedInstance].initialPushPayload);
    [self reportResultWithCallback:callback andError:nil andResult:[BrazeReactUtils sharedInstance].initialPushPayload];
  } else {
    RCTLogInfo(@"getInitialPushPayload() called but `initialPushPayload` is null. To fix this, use populateInitialPayloadFromLaunchOptions() or, with the scene life cycle, populateInitialPayloadFromNotificationResponse() to populate the initial payload value.");
    [self reportResultWithCallback:callback andError:nil andResult:nil];
  }
}

- (void)getDeviceId:(RCTResponseSenderBlock)callback {
  NSString *deviceId = [braze deviceId];
  [self reportResultWithCallback:callback andError:nil andResult:deviceId];
}

- (void)changeUser:(NSString *)userId signature:(NSString *)signature {
  RCTLogInfo(@"braze changeUser with values %@ %@", userId, signature);
  [braze changeUser:userId sdkAuthSignature:signature];
}

- (void)getUserId:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"getUserId called");
  NSString *userId = braze.user.identifier;
  if (!userId) {
    [self reportResultWithCallback:callback andError:@"User ID not found." andResult:userId];
  } else {
    [self reportResultWithCallback:callback andError:nil andResult:userId];
  }
}

- (void)addAlias:(NSString *)aliasName aliasLabel:(NSString *)aliasLabel {
  RCTLogInfo(@"braze.user addAlias with values %@ %@", aliasName, aliasLabel);
  [braze.user addAlias:aliasName label:aliasLabel];
}

- (void)registerPushToken:(NSString *)token {
  RCTLogInfo(@"braze registerPushToken with token %@", token);
  // Convert the token (hex representation) to NSData
  NSMutableData* tokenData = [NSMutableData data];
  unsigned char wholeByte;
  char byteChars[3] = {'\0','\0','\0'};
  for (int i = 0; i < token.length / 2; i++) {
    byteChars[0] = [token characterAtIndex:i * 2];
    byteChars[1] = [token characterAtIndex:i * 2 + 1];
    wholeByte = strtol(byteChars, NULL, 16);
    [tokenData appendBytes:&wholeByte length:1];
  }
  [braze.notifications registerDeviceToken:tokenData];
}

- (void)logCustomEvent:(NSString *)eventName
                  eventProperties:(NSDictionary *)eventProperties {
  RCTLogInfo(@"braze logCustomEvent with eventName %@", eventName);
  if (!eventProperties) {
    [braze logCustomEvent:eventName];
    return;
  }
  [braze logCustomEvent:eventName properties:[self parseDictionary:eventProperties]];
}

- (NSDictionary *)parseDictionary:(NSDictionary *)dictionary {
  NSArray *keys = [dictionary allKeys];
  NSMutableDictionary *parsedDictionary = [dictionary mutableCopy];
  for (NSString *key in keys) {
    if ([dictionary[key] isKindOfClass:[NSDictionary class]]){
      id type = dictionary[key][@"type"];
      if ([type isKindOfClass:[NSString class]] && [type isEqualToString:@"UNIX_timestamp"]) {
        double timestamp = [dictionary[key][@"value"] doubleValue];
        NSDate* nativeDate = [NSDate dateWithTimeIntervalSince1970:(timestamp / 1000.0)];
        [parsedDictionary setObject:nativeDate forKey:key];
      } else {
        NSDictionary *dictProperty = (NSDictionary *)dictionary[key];
        [parsedDictionary setObject:[self parseDictionary:dictProperty] forKey:key];
      }
    } else if ([dictionary[key] isKindOfClass:[NSArray class]]) {
      NSArray *array = (NSArray *)dictionary[key];
      [parsedDictionary setObject:[self parseArray:array] forKey:key];
    }
  }

  return parsedDictionary;
}

- (NSArray *)parseArray:(NSArray *)array {
  NSMutableArray *parsedArray = [array mutableCopy];
  for (int i = 0; i < array.count; i++) {
    if ([array[i] isKindOfClass:[NSDictionary class]]){
      id type = array[i][@"type"];
      if ([type isKindOfClass:[NSString class]] && [type isEqualToString:@"UNIX_timestamp"]) {
        double timestamp = [array[i][@"value"] doubleValue];
        NSDate* nativeDate = [NSDate dateWithTimeIntervalSince1970:(timestamp / 1000.0)];
        parsedArray[i] = nativeDate;
      } else {
        NSDictionary *dictionary = (NSDictionary *)array[i];
        parsedArray[i] = [self parseDictionary:dictionary];
      }
    } else if ([array[i] isKindOfClass:[NSArray class]]) {
      NSArray *arrayProperty = (NSArray *)array[i];
      parsedArray[i] = [self parseArray:arrayProperty];
    }
  }

  return parsedArray;
}

- (void)logPurchase:(NSString *)productId
                  price:(NSString *)price
           currencyCode:(NSString *)currencyCode
               quantity:(double)quantity
     purchaseProperties:(NSDictionary *)purchaseProperties {
  RCTLogInfo(@"braze logPurchase with productIdentifier %@", productId);
  double decimalPrice = [[NSDecimalNumber decimalNumberWithString:price] doubleValue];
  if (!purchaseProperties) {
    [braze logPurchase:productId currency:currencyCode price:decimalPrice quantity:quantity];
    return;
  }

  [braze logPurchase:productId currency:currencyCode price:decimalPrice quantity:quantity properties:[self parseDictionary:purchaseProperties]];
}

#pragma mark - User Attributes

- (void)setFirstName:(NSString *)firstName {
  RCTLogInfo(@"braze.user.firstName =  %@", firstName);
  [braze.user setFirstName:firstName];
}

- (void)setLastName:(NSString *)lastName {
  RCTLogInfo(@"braze.user.lastName =  %@", lastName);
  [braze.user setLastName:lastName];
}

- (void)setEmail:(NSString *)email {
  RCTLogInfo(@"braze.user.email =  %@", email);
  [braze.user setEmail:email];
}

- (void)setDateOfBirth:(double)year month:(double)month day:(double)day {
  // Use the Gregorian calendar to standardize the input regardless of user's device settings.
  NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
  NSDateComponents *components = [[NSDateComponents alloc] init];
  [components setDay:day];
  [components setMonth:month];
  [components setYear:year];
  NSDate *dateOfBirth = [calendar dateFromComponents:components];
  [braze.user setDateOfBirth:dateOfBirth];

  // Format the NSDate to NSString before logging
  NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
  [dateFormatter setDateFormat:@"yyyy-MM-dd"];
  NSString *dateString = [dateFormatter stringFromDate:dateOfBirth];
  RCTLogInfo(@"braze.user.dateOfBirth = %@", dateString);
}

- (void)setCountry:(NSString *)country {
  RCTLogInfo(@"braze.user.country =  %@", country);
  [braze.user setCountry:country];
}

- (void)setHomeCity:(NSString *)homeCity {
  RCTLogInfo(@"braze.user.homeCity =  %@", homeCity);
  [braze.user setHomeCity:homeCity];
}

- (void)setGender:(NSString *)gender callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.gender =  %@", gender);
  if (!gender) {
    [braze.user setGender:nil];
    [self reportResultWithCallback:callback
                          andError:nil
                         andResult:@(YES)];
  } else if ([[gender capitalizedString] hasPrefix:@"F"]) {
    [braze.user setGender:BRZUserGender.female];
    [self reportResultWithCallback:callback
                          andError:nil
                         andResult:@(YES)];
  } else if ([[gender capitalizedString] hasPrefix:@"M"]) {
    [braze.user setGender:BRZUserGender.male];
    [self reportResultWithCallback:callback
                          andError:nil
                         andResult:@(YES)];
  } else if ([[gender capitalizedString] hasPrefix:@"N"]) {
    [braze.user setGender:BRZUserGender.notApplicable];
    [self reportResultWithCallback:callback
                          andError:nil
                         andResult:@(YES)];
  } else if ([[gender capitalizedString] hasPrefix:@"O"]) {
    [braze.user setGender:BRZUserGender.other];
    [self reportResultWithCallback:callback
                          andError:nil
                         andResult:@(YES)];
  } else if ([[gender capitalizedString] hasPrefix:@"P"]) {
    [braze.user setGender:BRZUserGender.preferNotToSay];
    [self reportResultWithCallback:callback
                          andError:nil
                         andResult:@(YES)];
  } else if ([[gender capitalizedString] hasPrefix:@"U"]) {
    [braze.user setGender:BRZUserGender.unknown];
    [self reportResultWithCallback:callback
                          andError:nil
                         andResult:@(YES)];
  } else {
    NSString *error = [NSString stringWithFormat:@"Invalid input %@. Gender not set.", gender];
    [self reportResultWithCallback:callback
                          andError:error
                         andResult:@(NO)];
  }
}

- (void)setLanguage:(NSString *)language {
  RCTLogInfo(@"braze.user.language =  %@", language);
  [braze.user setLanguage:language];
}

- (void)setPhoneNumber:(NSString *)phone {
  RCTLogInfo(@"braze.user.phone =  %@", phone);
  [braze.user setPhoneNumber:phone];
}

- (void)addToSubscriptionGroup:(NSString *)groupId callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user addToSubscriptionGroupWithGroupId:groupId: =  %@", groupId);
  [braze.user addToSubscriptionGroupWithGroupId:groupId];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)removeFromSubscriptionGroup:(NSString *)groupId callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user removeFromSubscriptionGroup: =  %@", groupId);
  [braze.user removeFromSubscriptionGroupWithGroupId:groupId];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setEmailNotificationSubscriptionType:(NSString *)notificationSubscriptionType callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user.emailNotificationSubscriptionType =  %@", notificationSubscriptionType);
  BRZUserSubscriptionState emailNotificationSubscriptionType = [self userSubscriptionStateFrom:notificationSubscriptionType];
  [braze.user setEmailSubscriptionState:emailNotificationSubscriptionType];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setPushNotificationSubscriptionType:(NSString *)notificationSubscriptionType callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.pushNotificationSubscriptionType =  %@", notificationSubscriptionType);
  BRZUserSubscriptionState pushNotificationSubscriptionType = [self userSubscriptionStateFrom:notificationSubscriptionType];
  [braze.user setPushNotificationSubscriptionState:pushNotificationSubscriptionType];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setBoolCustomUserAttribute:(NSString *)key value:(BOOL)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setCustomAttributeWithKey:AndBoolValue: =  %@", key);
  [braze.user setCustomAttributeWithKey:key boolValue:value];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setStringCustomUserAttribute:(NSString *)key value:(NSString *)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setCustomAttributeWithKey:AndStringValue: =  %@", key);
  [braze.user setCustomAttributeWithKey:key stringValue:value];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setDoubleCustomUserAttribute:(NSString *)key value:(double)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setCustomAttributeWithKey:AndDoubleValue: =  %@", key);
  [braze.user setCustomAttributeWithKey:key doubleValue:value];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setDateCustomUserAttribute:(NSString *)key value:(double)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setCustomAttributeWithKey:AndDateValue: =  %@", key);
  NSDate *date = [NSDate dateWithTimeIntervalSince1970:value];
  [braze.user setCustomAttributeWithKey:key dateValue:date];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setIntCustomUserAttribute:(NSString *)key value:(double)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setCustomAttributeWithKey:AndIntValue: =  %@", key);
  NSInteger intValue = (NSInteger)value;
  [braze.user setCustomAttributeWithKey:key intValue:intValue];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setCustomUserAttributeObject:(NSString *)key
                  value:(NSDictionary *)value
                  merge:(BOOL)merge
                  callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setCustomUserAttributeObject:object:: =  %@", key);
  [braze.user setNestedCustomAttributeDictionaryWithKey:key value:value merge:merge];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setCustomUserAttributeArray:(NSString *)key value:(NSArray *)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setCustomUserAttributeArray:array:: =  %@", key);
  for (id item in value) {
    if (![item isKindOfClass:[NSString class]]) {
      RCTLogInfo(@"Custom attribute array contains element that is not of type string. Aborting.");
      [self reportResultWithCallback:callback
                            andError:nil
                           andResult:@(NO)];
      return;
    }
  }
  [braze.user setCustomAttributeArrayWithKey:key array:value];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setCustomUserAttributeObjectArray:(NSString *)key value:(NSArray *)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setCustomUserAttributeObjectArray:array:: =  %@", key);
  for (id item in value) {
    if (![item isKindOfClass:[NSDictionary class]]) {
      RCTLogInfo(@"Custom attribute array contains element that is not of type object. Aborting.");
      [self reportResultWithCallback:callback
                            andError:nil
                           andResult:@(NO)];
      return;
    }
  }
  [braze.user setNestedCustomAttributeArrayWithKey:key value:value];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)unsetCustomUserAttribute:(NSString *)key callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user unsetCustomUserAttribute: =  %@", key);
  [braze.user unsetCustomAttributeWithKey:key];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)incrementCustomUserAttribute:(NSString *)key value:(double)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user incrementCustomUserAttribute: =  %@", key);
  [braze.user incrementCustomUserAttribute:key by:value];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)addToCustomUserAttributeArray:(NSString *)key value:(NSString *)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user addToCustomAttributeArray: =  %@", key);
  [braze.user addToCustomAttributeStringArrayWithKey:key value:value];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)removeFromCustomUserAttributeArray:(NSString *)key value:(NSString *)value callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user removeFromCustomAttributeArrayWithKey: =  %@", key);
  [braze.user removeFromCustomAttributeStringArrayWithKey:key value:value];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)setAttributionData:(NSString *)network campaign:(NSString *)campaign adGroup:(NSString *)adGroup creative:(NSString *)creative {
  RCTLogInfo(@"braze.user setAttributionData");
  BRZUserAttributionData *attributionData = [[BRZUserAttributionData alloc]
                                             initWithNetwork:network
                                             campaign:campaign
                                             adGroup:adGroup
                                             creative:creative];
  [braze.user setAttributionData:attributionData];
}

- (void)setLastKnownLocation:(double)latitude
                  longitude:(double)longitude
                  altitude:(double)altitude
                  horizontalAccuracy:(double)horizontalAccuracy
                  verticalAccuracy:(double)verticalAccuracy {
  RCTLogInfo(@"setLastKnownLocationWithLatitude called with latitude: %g, longitude: %g, horizontalAccuracy: %g, altitude: %g, and verticalAccuracy: %g", latitude, longitude, horizontalAccuracy, altitude, verticalAccuracy);
  if (horizontalAccuracy < 0) {
    RCTLogInfo(@"Horizontal accuracy is invalid. This is a no-op in iOS.");
  } else if (verticalAccuracy < 0) {
    // Having an invalid `verticalAccuracy` will automatically nullify `altitude` in the Swift SDK.
    [braze.user setLastKnownLocationWithLatitude:latitude longitude:longitude horizontalAccuracy:horizontalAccuracy];
  } else {
    [braze.user setLastKnownLocationWithLatitude:latitude longitude:longitude altitude:altitude horizontalAccuracy:horizontalAccuracy verticalAccuracy:verticalAccuracy];
  }
}

#pragma mark - Content Cards

/// Returns the content card for the associated id, or nil if not found.
- (nullable BRZContentCardRaw *)getContentCardById:(NSString *)idString {
  NSArray<BRZContentCardRaw *> *cards = braze.contentCards.cards;
  NSPredicate *predicate = [NSPredicate predicateWithFormat:@"identifier == %@", idString];
  NSArray *filteredArray = [cards filteredArrayUsingPredicate:predicate];
  if ([filteredArray count]) {
    return filteredArray[0];
  }
  return nil;
}

- (void)launchContentCards:(BOOL)dismissAutomaticallyOnCardClick {
  RCTLogInfo(@"launchContentCards called");
  [self.uiHandler launchContentCards:braze
                dismissAutomatically:dismissAutomaticallyOnCardClick];
}

- (void)getContentCards:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject {
  RCTLogInfo(@"getContentCards called");

  [braze.contentCards requestRefreshWithCompletion:^(
    NSArray<BRZContentCardRaw *> *_Nullable cards,
    NSError *_Nullable refreshError) {
      if (refreshError) {
        reject(@"Content Card refresh error", refreshError.description, refreshError);
        return;
      }
      resolve([BrazeReactDataTranslator formatContentCards:cards]);
    }];
}

- (void)getCachedContentCards:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject {
    RCTLogInfo(@"getCachedContentCards called");
    resolve([BrazeReactDataTranslator formatContentCards:braze.contentCards.cards]);
}

- (void)logContentCardClicked:(NSString *)idString {
  BRZContentCardRaw *cardToClick = [self getContentCardById:idString];
  if (cardToClick) {
    RCTLogInfo(@"logContentCardClicked with id %@", idString);
    [cardToClick logClickUsing:braze];
  }
}

- (void)logContentCardDismissed:(NSString *)idString {
  BRZContentCardRaw *cardToClick = [self getContentCardById:idString];
  if (cardToClick) {
    RCTLogInfo(@"logDismissed with id %@", idString);
    [cardToClick logDismissedUsing:braze];
  }
}

- (void)logContentCardImpression:(NSString *)idString {
  BRZContentCardRaw *cardToClick = [self getContentCardById:idString];
  if (cardToClick) {
    RCTLogInfo(@"logContentCardImpression with id %@", idString);
    [cardToClick logImpressionUsing:braze];
  }
}

- (void)processContentCardClickAction:(NSString *)idString {
  BRZContentCardRaw *cardToPerformAction = [self getContentCardById:idString];
  if (cardToPerformAction) {
      NSURL* url = cardToPerformAction.url;
      BOOL useWebView = cardToPerformAction.useWebView;
        
      if (url != nil) {
        RCTLogInfo(@"processContentCardClickAction trying %@", url);
        cardToPerformAction.context = [[BRZContentCardContext alloc] initWithCardRaw:cardToPerformAction using:braze];
        [cardToPerformAction.context processClickActionWithURL:url useWebView:useWebView];
      }
    } else {
      RCTLogInfo(@"processContentCardClickAction could not parse card");
    }
}

#pragma mark - Banner Cards

- (void)getBanner:(NSString *)placementId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject {
  [braze.banners getBannerFor:placementId completion:^(BRZBanner * _Nullable banner) {
    if (!banner) {
      NSLog(@"No banner found for placementId: %@", placementId);
      resolve([NSNull null]);
      return;
    }
    resolve([BrazeReactDataTranslator formatBanner:banner]);
  }];
}

- (void)requestBannersRefresh:(NSArray *)placementIds {
  [braze.banners requestBannersRefreshForPlacementIds:placementIds
                                           completion:^(NSDictionary<NSString *,BRZBanner *> * _Nullable banners, NSError * _Nullable error) {
    if (error) {
      // Use `RCTLogInfo` instead of `RCTLogError` to avoid throwing a hard error.
      RCTLogInfo(@"Error refreshing banners: %@", error);
    } else if (banners) {
      RCTLogInfo(@"Refreshed Banners.");
    }
  }];
}

- (void)logBannerImpression:(NSString *)placementId {
  [braze.banners getBannerFor:placementId completion:^(BRZBanner * _Nullable banner) {
    if (banner) {
      RCTLogInfo(@"logBannerImpression with placementId %@", placementId);
      [banner logImpressionUsing:braze];
    } else {
      RCTLogInfo(@"logBannerImpression: No banner found for placementId %@", placementId);
    }
  }];
}

- (void)logBannerClick:(NSString *)placementId buttonId:(NSString *)buttonId {
  [braze.banners getBannerFor:placementId completion:^(BRZBanner * _Nullable banner) {
    if (banner) {
      RCTLogInfo(@"logBannerClick with placementId %@, buttonId %@", placementId, buttonId);
      [banner logClickWithButtonId:buttonId using:braze];
    } else {
      RCTLogInfo(@"logBannerClick: No banner found for placementId %@", placementId);
    }
  }];
}

- (void)dismissBanner:(NSString *)placementId {
  dispatch_async(dispatch_get_main_queue(), ^{
    [braze.banners getBannerFor:placementId completion:^(BRZBanner * _Nullable banner) {
      if (banner) {
        RCTLogInfo(@"dismissBanner with placementId %@", placementId);
        [banner dismissUsing:braze];
      } else {
        RCTLogInfo(@"dismissBanner: No banner found for placementId %@", placementId);
      }
    }];
  });
}

#pragma mark - Other bindings

- (void)wipeData {
  [braze wipeData];
}

- (void)disableSDK {
  [braze setEnabled:NO];
}

- (void)enableSDK {
  [braze setEnabled:YES];
}

- (void)requestLocationInitialization {
  RCTLogInfo(@"Warning: This is an Android only feature.");
}

- (void)requestGeofences:(double)latitude longitude:(double)longitude {
  RCTLogInfo(@"braze requestGeofencesWithLongitude:latitude: with latitude %g and longitude %g", latitude, longitude);
  [braze requestGeofencesWithLatitude:latitude longitude:longitude];
}

- (void)requestImmediateDataFlush {
  RCTLogInfo(@"requestImmediateDataFlush called");
  [braze requestImmediateDataFlush];
}

- (void)setLocationCustomAttribute:(NSString *)key latitude:(double)latitude longitude:(double)longitude callback:(RCTResponseSenderBlock)callback {
  RCTLogInfo(@"braze.user setLocationCustomAttribute:latitude:longitude:: =  %@", key);
  [braze.user setLocationCustomAttributeWithKey:key latitude:latitude longitude:longitude];
  [self reportResultWithCallback:callback
                        andError:nil
                       andResult:@(YES)];
}

- (void)requestContentCardsRefresh {
  RCTLogInfo(@"requestContentCardsRefresh called");
  [braze.contentCards requestRefresh];
}

#pragma mark - SDK Authentication

- (void)setSdkAuthenticationSignature:(NSString *)signature
{
  RCTLogInfo(@"braze setSDKAuthenticationSignature with value: %@", signature);
  [braze setSDKAuthenticationSignature:signature];
}

#pragma mark - Push Notifications

// Rejects a push-unregistration / logout promise. Swift mapping already puts `isRetriable` and
// (when present) `httpStatusCode` in userInfo so the JS layer can build a
// `BrazePushUnregistrationError`.
static void RCTRejectPushUnregistration(RCTPromiseRejectBlock reject,
                                        NSString *code,
                                        NSError *error) {
  // Fallbacks in case the error is nil
  NSString *domain = error.domain ?: @"UnknownDomain";
  NSInteger errorCode = error ? error.code : -1;
  NSString *message = error.localizedDescription ?: @"An unknown error occurred during push unregistration.";

  NSMutableDictionary *userInfo = [error.userInfo mutableCopy] ?: [NSMutableDictionary dictionary];
  userInfo[@"isRetriable"] = error.userInfo[@"isRetriable"] ?: @NO;
  NSNumber *httpStatusCode = error.userInfo[@"httpStatusCode"];
  if (httpStatusCode != nil) {
    userInfo[@"httpStatusCode"] = httpStatusCode;
  }

  NSError *jsError = [NSError errorWithDomain:domain code:errorCode userInfo:userInfo];
  reject(code ?: domain, message, jsError);
}

- (void)unregisterPush:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject {
  RCTLogInfo(@"unregisterPush called");
  [BrazeReactPushLogout unregisterPush:braze
                            completion:^(NSError * _Nullable error) {
    if (error != nil) {
      RCTRejectPushUnregistration(reject, error.domain, error);
      return;
    }
    resolve(nil);
  }];
}

- (void)logout:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject {
  RCTLogInfo(@"logout called");
  [BrazeReactPushLogout logout:braze
                    completion:^(NSError * _Nullable error) {
    if (error != nil) {
      RCTRejectPushUnregistration(reject, error.domain, error);
      return;
    }
    resolve(nil);
  }];
}

- (void)requestPushPermission:(NSDictionary *)permissions {
  UNAuthorizationOptions options = UNAuthorizationOptionNone;
  if ([permissions[@"alert"] isEqual:@(YES)]) {
    options |= UNAuthorizationOptionAlert;
  }
  if ([permissions[@"badge"] isEqual:@(YES)]) {
    options |= UNAuthorizationOptionBadge;
  }
  if ([permissions[@"sound"] isEqual:@(YES)]) {
    options |= UNAuthorizationOptionSound;
  }
  if ([permissions[@"provisional"] isEqual:@(YES)]) {
    options |= UNAuthorizationOptionProvisional;
  }

  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  [center requestAuthorizationWithOptions:options
                        completionHandler:^(BOOL granted, NSError *_Nullable error) {
      if (error) {
          RCTLogInfo(@"Error while requesting permission: %@", error);
      } else {
          RCTLogInfo(@"Notification authorization, granted: %s", granted ? "true" : "false");
      }
  }];
}

#pragma mark - In-App Messages

- (void)subscribeToInAppMessage:(BOOL)useBrazeUI
                  callback:(RCTResponseSenderBlock)callback {
  [self.eventSubscriptionHandler configureInAppMessageHandling:useBrazeUI];
}

- (void)hideCurrentInAppMessage {
  RCTLogInfo(@"hideCurrentInAppMessage called");
  [self.uiHandler dismissInAppMessage:braze];
}

- (void)logInAppMessageClicked:(NSString *)inAppMessageString {
  RCTLogInfo(@"logInAppMessageClicked called with value %@", inAppMessageString);
  BRZInAppMessageRaw *inAppMessage = [self getInAppMessageFromString:inAppMessageString braze:braze];
  if (inAppMessage) {
    [inAppMessage logClickWithButtonId:nil using:braze];
  }
}

- (void)logInAppMessageImpression:(NSString *)inAppMessageString {
  RCTLogInfo(@"logInAppMessageImpression called with value %@", inAppMessageString);
  BRZInAppMessageRaw *inAppMessage = [self getInAppMessageFromString:inAppMessageString braze:braze];
  if (inAppMessage) {
    [inAppMessage logImpressionUsing:braze];
  }
}

- (void)performInAppMessageAction:(NSString *)inAppMessageString buttonId:(double)buttonId {
  RCTLogInfo(@"performInAppMessageAction called with value %@", inAppMessageString);
  BRZInAppMessageRaw *inAppMessage = [self getInAppMessageFromString:inAppMessageString braze:braze];
  if (inAppMessage) {
    NSURL* url = nil;
    BOOL useWebView = NO;
    BRZInAppMessageRawClickAction clickAction = BRZInAppMessageRawClickActionURL;
      
    if (buttonId < 0) {
      url = inAppMessage.url;
      useWebView = inAppMessage.useWebView;
      clickAction = inAppMessage.clickAction;
    } else {
      for(int i = 0; i < inAppMessage.buttons.count; i++) {
        if (inAppMessage.buttons[i].identifier == buttonId) {
          url = inAppMessage.buttons[i].url;
          useWebView = inAppMessage.buttons[i].useWebView;
          clickAction = inAppMessage.buttons[i].clickAction;
        }
      }
    }
      
    RCTLogInfo(@"performInAppMessageAction trying %@", inAppMessage.url);
    inAppMessage.context = [[BRZInAppMessageContext alloc] initWithMessageRaw:inAppMessage using:braze];
    [inAppMessage.context processClickAction:clickAction url:url useWebView:useWebView];
  } else {
    RCTLogInfo(@"performInAppMessageAction could not parse inAppMessage");
  }
}

- (void)logInAppMessageButtonClicked:(NSString *)inAppMessageString  buttonId:(double)buttonId {
  RCTLogInfo(@"logInAppMessageButtonClicked called with value %@", inAppMessageString);

  BRZInAppMessageRaw *inAppMessage = [self getInAppMessageFromString:inAppMessageString braze:braze];
  if (inAppMessage) {
    [inAppMessage logClickWithButtonId:[@(buttonId) stringValue] using:braze];
  }
}

/// Returns the in-app message for the JSON string. If the JSON fails decoding, returns nil.
- (BRZInAppMessageRaw *)getInAppMessageFromString:(NSString *)inAppMessageJSONString
                                            braze:(Braze *)braze {
  NSData *inAppMessageData = [inAppMessageJSONString dataUsingEncoding:NSUTF8StringEncoding];
  BRZInAppMessageRaw *message = [BRZInAppMessageRaw decodingWithJson:inAppMessageData];
  if (message) {
    return message;
  }
  return nil;
}

#pragma mark - Feature Flags

- (void)refreshFeatureFlags {
  RCTLogInfo(@"refreshFeatureFlags called");
  [braze.featureFlags requestRefresh];
}

- (void)logFeatureFlagImpression:(NSString *)flagId {
  RCTLogInfo(@"logFeatureFlagImpression called for ID %@", flagId);
  [braze.featureFlags logFeatureFlagImpressionWithId:flagId];
}

- (void)getFeatureFlag:(NSString *)flagId
                  resolve:(RCTPromiseResolveBlock)resolve
                   reject:(RCTPromiseRejectBlock)reject {
  RCTLogInfo(@"getFeatureFlag called for ID %@", flagId);
  BRZFeatureFlag *featureFlag = [braze.featureFlags featureFlagWithId:flagId];
  if (!featureFlag) {
    resolve([NSNull null]);
    return;
  }
  NSError* error = nil;
  id flagJSON = [NSJSONSerialization JSONObjectWithData:[featureFlag json]
                                                options:NSJSONReadingMutableContainers
                                                  error:&error];
  if (error) {
    reject(@"Unable to parse Feature Flag", error.description, error);
  } else {
    resolve(flagJSON);
  }
}

- (void)getAllFeatureFlags:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject {
  RCTLogInfo(@"getAllFeatureFlags called");
  resolve([BrazeReactDataTranslator formatFeatureFlags:braze.featureFlags.featureFlags]);
}

- (void)getFeatureFlagBooleanProperty:(NSString *)flagId
                  key:(NSString *)key
              resolve:(RCTPromiseResolveBlock)resolve
               reject:(RCTPromiseRejectBlock)reject {
  RCTLogWarn(@"`getFeatureFlagBooleanProperty` is deprecated. Use `getBooleanProperty(key)` instead.");
  BRZFeatureFlag *featureFlag = [braze.featureFlags featureFlagWithId:flagId];
  NSNumber *boolProperty = [featureFlag boolPropertyForKey:key];
  // Return an explicit `NSNull` to avoid returning `undefined` in the JS layer.
  resolve(boolProperty ? boolProperty : [NSNull null]);
}

- (void)getFeatureFlagStringProperty:(NSString *)flagId
                 key:(NSString *)key
             resolve:(RCTPromiseResolveBlock)resolve
              reject:(RCTPromiseRejectBlock)reject {
  RCTLogWarn(@"`getFeatureFlagStringProperty` is deprecated. Use `getStringProperty(key)` instead.");
  BRZFeatureFlag *featureFlag = [braze.featureFlags featureFlagWithId:flagId];
  NSString *stringProperty = [featureFlag stringPropertyForKey:key];
  // Return an explicit `NSNull` to avoid returning `undefined` in the JS layer.
  resolve(stringProperty ? stringProperty : [NSNull null]);
}

- (void)getFeatureFlagNumberProperty:(NSString *)flagId
                  key:(NSString *)key
              resolve:(RCTPromiseResolveBlock)resolve
               reject:(RCTPromiseRejectBlock)reject {
  RCTLogWarn(@"`getFeatureFlagNumberProperty` is deprecated. Use `getNumberProperty(key)` instead.");
  BRZFeatureFlag *featureFlag = [braze.featureFlags featureFlagWithId:flagId];
  NSNumber *numberProperty = [featureFlag numberPropertyForKey:key];
  // Return an explicit `NSNull` to avoid returning `undefined` in the JS layer.
  resolve(numberProperty ? numberProperty : [NSNull null]);
}

- (void)getFeatureFlagJSONProperty:(NSString *)flagId
                               key:(NSString *)key
                           resolve:(RCTPromiseResolveBlock)resolve
                            reject:(RCTPromiseRejectBlock)reject {
  RCTLogWarn(@"`getFeatureFlagJSONProperty` is deprecated. Use `getJSONProperty(key)` instead.");
  BRZFeatureFlag *featureFlag = [braze.featureFlags featureFlagWithId:flagId];
  NSDictionary *jsonProperty = RCTJSONClean([featureFlag jsonPropertyForKey:key]);
  resolve(jsonProperty ? jsonProperty : [NSNull null]);
}

- (void)getFeatureFlagTimestampProperty:(NSString *)flagId
                               key:(NSString *)key
                           resolve:(RCTPromiseResolveBlock)resolve
                            reject:(RCTPromiseRejectBlock)reject {
  RCTLogWarn(@"`getFeatureFlagTimestampProperty` is deprecated. Use `getTimestampProperty(key)` instead.");
  BRZFeatureFlag *featureFlag = [braze.featureFlags featureFlagWithId:flagId];
  NSNumber *timestampProperty = [featureFlag timestampPropertyForKey:key];
  resolve(timestampProperty ? timestampProperty : [NSNull null]);
}

- (void)getFeatureFlagImageProperty:(NSString *)flagId
                               key:(NSString *)key
                           resolve:(RCTPromiseResolveBlock)resolve
                            reject:(RCTPromiseRejectBlock)reject {
  RCTLogWarn(@"`getFeatureFlagImageProperty` is deprecated. Use `getImageProperty(key)` instead.");
  BRZFeatureFlag *featureFlag = [braze.featureFlags featureFlagWithId:flagId];
  NSString *imageProperty = [featureFlag imagePropertyForKey:key];
  resolve(imageProperty ? imageProperty : [NSNull null]);
}

#pragma mark - Privacy Tracking

- (void)setAdTrackingEnabled:(BOOL)adTrackingEnabled
                  googleAdvertisingId:(NSString *)googleAdvertisingId {
  // Ignore `googleAdvertisingId` - relevant only for Android.
  if (adTrackingEnabled) {
    RCTLogInfo(@"Ad tracking enabled");
  } else {
    RCTLogInfo(@"Ad tracking disabled");
  }
  [braze setAdTrackingEnabled:adTrackingEnabled];
}

- (void)setIdentifierForAdvertiser:(NSString *)identifierForAdvertiser {
  RCTLogInfo(@"setIdentifierForAdvertiser called with value: %@", identifierForAdvertiser);
  [braze setIdentifierForAdvertiser:identifierForAdvertiser];
}

- (void)setIdentifierForVendor:(NSString *)identifierForVendor {
  RCTLogInfo(@"setIdentifierForVendor called with value: %@", identifierForVendor);
  [braze setIdentifierForVendor:identifierForVendor];
}

- (void)updateTrackingPropertyAllowList:(NSDictionary *)allowList {
  NSArray<NSString *> *adding = allowList[@"adding"];
  NSArray<NSString *> *removing = allowList[@"removing"];
  NSArray<NSString *> *addingCustomEvents = allowList[@"addingCustomEvents"];
  NSArray<NSString *> *removingCustomEvents = allowList[@"removingCustomEvents"];
  NSArray<NSString *> *addingCustomAttributes = allowList[@"addingCustomAttributes"];
  NSArray<NSString *> *removingCustomAttributes = allowList[@"removingCustomAttributes"];

  NSMutableSet<BRZTrackingProperty *> *addingSet = [NSMutableSet set];
  NSMutableSet<BRZTrackingProperty *> *removingSet = [NSMutableSet set];

  if (adding.count > 0) {
    for (NSString *propertyString in adding) {
      [addingSet addObject:convertTrackingProperty(propertyString)];
    }
  }
  if (removing.count > 0) {
    for (NSString *propertyString in removing) {
      [removingSet addObject:convertTrackingProperty(propertyString)];
    }
  }

  // Parse custom strings
  if (addingCustomEvents.count > 0) {
    NSSet<NSString *> *customEvents = [NSSet setWithArray:addingCustomEvents];
    [addingSet addObject:[BRZTrackingProperty customEventWithEvents:customEvents]];
  }
  if (removingCustomEvents.count > 0) {
    NSSet<NSString *> *customEvents = [NSSet setWithArray:removingCustomEvents];
    [removingSet addObject:[BRZTrackingProperty customAttributeWithAttributes:customEvents]];
  }
  if (addingCustomAttributes.count > 0) {
    NSSet<NSString *> *customAttributes = [NSSet setWithArray:addingCustomAttributes];
    [addingSet addObject:[BRZTrackingProperty customAttributeWithAttributes:customAttributes]];
  }
  if (removingCustomAttributes.count > 0) {
    NSSet<NSString *> *customAttributes = [NSSet setWithArray:removingCustomAttributes];
    [removingSet addObject:[BRZTrackingProperty customAttributeWithAttributes:customAttributes]];
  }

  RCTLogInfo(@"Updating tracking allow list by adding: %@, removing %@", addingSet, removingSet);
  [braze updateTrackingAllowListAdding:addingSet removing:removingSet];
}

static BRZTrackingProperty *convertTrackingProperty(NSString *propertyString) {
  if ([propertyString isEqualToString:@"all_custom_attributes"]) {
    return BRZTrackingProperty.allCustomAttributes;
  } else if ([propertyString isEqualToString:@"all_custom_events"]) {
    return BRZTrackingProperty.allCustomEvents;
  } else if ([propertyString isEqualToString:@"analytics_events"]) {
    return BRZTrackingProperty.analyticsEvents;
  } else if ([propertyString isEqualToString:@"attribution_data"]) {
    return BRZTrackingProperty.attributionData;
  } else if ([propertyString isEqualToString:@"country"]) {
    return BRZTrackingProperty.country;
  } else if ([propertyString isEqualToString:@"dob"]) {
    return BRZTrackingProperty.dateOfBirth;
  } else if ([propertyString isEqualToString:@"device_data"]) {
    return BRZTrackingProperty.deviceData;
  } else if ([propertyString isEqualToString:@"email"]) {
    return BRZTrackingProperty.email;
  } else if ([propertyString isEqualToString:@"email_subscription_state"]) {
    return BRZTrackingProperty.emailSubscriptionState;
  } else if ([propertyString isEqualToString:@"everything"]) {
    return BRZTrackingProperty.everything;
  } else if ([propertyString isEqualToString:@"first_name"]) {
    return BRZTrackingProperty.firstName;
  } else if ([propertyString isEqualToString:@"gender"]) {
    return BRZTrackingProperty.gender;
  } else if ([propertyString isEqualToString:@"home_city"]) {
    return BRZTrackingProperty.homeCity;
  } else if ([propertyString isEqualToString:@"language"]) {
    return BRZTrackingProperty.language;
  } else if ([propertyString isEqualToString:@"last_name"]) {
    return BRZTrackingProperty.lastName;
  } else if ([propertyString isEqualToString:@"notification_subscription_state"]) {
    return BRZTrackingProperty.notificationSubscriptionState;
  } else if ([propertyString isEqualToString:@"phone_number"]) {
    return BRZTrackingProperty.phoneNumber;
  } else if ([propertyString isEqualToString:@"push_token"]) {
    return BRZTrackingProperty.pushToken;
  } else {
    RCTLogInfo(@"Invalid tracking property: %@", propertyString);
    return nil;
  }
}

- (std::shared_ptr<facebook::react::TurboModule>)getTurboModule:(const facebook::react::ObjCTurboModule::InitParams &)params {
  return std::make_shared<facebook::react::NativeBrazeReactModuleSpecJSI>(params);
}

@end
