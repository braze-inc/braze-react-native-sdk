#import <Foundation/Foundation.h>

#import <BrazeKit/BrazeKit-Swift.h>

// The TurboModule spec conformance is declared in `BrazeReactBridge.mm`. The generated spec header is
// Objective-C++ only, so importing it here would break Swift and Objective-C importers of this header.
@interface BrazeReactBridge: NSObject

/// Intializes the Braze instance based on a configuration. This same instance is also used by the Braze bridge.
/// - Parameters:
///   - configuration: The customizable configuration from the host app.
+ (Braze *)initBraze:(BRZConfiguration *)configuration
    __attribute__((deprecated("Use BrazeReactInitializer.configure(_:postInitialization:) to set up configuration, then call Braze.initialize(apiKey, endpoint) from JavaScript.")));

@end
