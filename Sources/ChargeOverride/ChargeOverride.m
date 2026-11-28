#import "ChargeOverride.h"
#import <dlfcn.h>
#import <objc/runtime.h>

@protocol UCSmartChargeClient
- (instancetype)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSUInteger)isMCLCurrentlyEnabled:(NSError **)error;
- (unsigned char)getMCLLimitWithError:(NSError **)error;
- (BOOL)smartChargingUIState:(NSUInteger *)state
                 chargeLimit:(NSUInteger *)limit
     chargingOverrideAllowed:(BOOL *)allowed
                   withError:(NSError **)error;
- (BOOL)temporarilyDisableMCL:(NSError **)error;
- (BOOL)temporarilyEnableCharging:(NSError **)error;
@end

typedef NS_ENUM(NSUInteger, UCOverride) { UCUnavailable, UCManualLimit, UCChargingPause };

#if defined(__arm64__)
static BOOL UCMatches(Class cls, SEL selector, const char *result, NSArray<NSString *> *arguments) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return NO;
    NSMethodSignature *signature = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    if (!signature || strcmp(signature.methodReturnType, result) ||
        signature.numberOfArguments != arguments.count + 2) return NO;
    for (NSUInteger index = 0; index < arguments.count; index++) {
        if (strcmp([signature getArgumentTypeAtIndex:index + 2], arguments[index].UTF8String)) return NO;
    }
    return YES;
}

static Class UCClientClass(void) {
    static Class client;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSInteger major = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
        NSInteger minor = NSProcessInfo.processInfo.operatingSystemVersion.minorVersion;
        if (!((major == 26 && minor >= 4) || major == 27)) return;

        // Keep PowerUI loaded if it registers Objective-C classes.
        if (!dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW | RTLD_LOCAL)) return;
        Class candidate = NSClassFromString(@"PowerUISmartChargeClient");
        if (!candidate) return;
        NSArray *error = @[@(@encode(NSError *__autoreleasing *))];
        if (UCMatches(candidate, @selector(initWithClientName:), @encode(id), @[@(@encode(id))]) &&
            UCMatches(candidate, @selector(isMCLSupported), @encode(BOOL), @[]) &&
            UCMatches(candidate, @selector(isMCLCurrentlyEnabled:), @encode(NSUInteger), error) &&
            UCMatches(candidate, @selector(getMCLLimitWithError:), @encode(unsigned char), error) &&
            UCMatches(candidate, @selector(smartChargingUIState:chargeLimit:chargingOverrideAllowed:withError:),
                      @encode(BOOL), @[@(@encode(NSUInteger *)), @(@encode(NSUInteger *)),
                                      @(@encode(BOOL *)), error[0]])) {
            client = candidate;
        }
    });
    return client;
}

static UCOverride UCOperation(id<UCSmartChargeClient> client, BOOL charging) {
    if (![client isMCLSupported]) return UCUnavailable;
    NSError *error = nil;
    NSUInteger enabled = [client isMCLCurrentlyEnabled:&error];
    // PowerUI reports 3 during a temporary override. Treat unknown states as unavailable.
    if (error || enabled > 1) return UCUnavailable;
    unsigned char limit = [client getMCLLimitWithError:&error];
    if (error) return UCUnavailable;

    NSUInteger uiState = 0, uiLimit = 0;
    BOOL overrideAllowed = NO;
    if (![client smartChargingUIState:&uiState chargeLimit:&uiLimit
              chargingOverrideAllowed:&overrideAllowed withError:&error] || error) return UCUnavailable;

    Class cls = object_getClass(client);
    NSArray *errorArgument = @[@(@encode(NSError *__autoreleasing *))];
    if (enabled == 1 && limit >= 80 && limit < 100) {
        return UCMatches(cls, @selector(temporarilyDisableMCL:), @encode(BOOL), errorArgument)
            ? UCManualLimit : UCUnavailable;
    }
    if (!charging && overrideAllowed &&
        UCMatches(cls, @selector(temporarilyEnableCharging:), @encode(BOOL), errorArgument)) {
        return UCChargingPause;
    }
    return UCUnavailable;
}
#endif

static BOOL UCChargeToFull(BOOL charging, BOOL request) {
#if defined(__arm64__)
    id<UCSmartChargeClient> client = nil;
    @try {
        Class cls = UCClientClass();
        if (!cls) return NO;
        client = [(id<UCSmartChargeClient>)[cls alloc] initWithClientName:@"Utilipilled"];
        if (!client) return NO;
        UCOverride operation = UCOperation(client, charging);
        if (!request || operation == UCUnavailable) return operation != UCUnavailable;

        // macOS owns the lifetime of the override and the saved charge limit.
        NSError *error = nil;
        BOOL accepted = operation == UCManualLimit
            ? [client temporarilyDisableMCL:&error]
            : [client temporarilyEnableCharging:&error];
        return accepted && error == nil;
    } @catch (NSException *exception) {
        return NO;
    } @finally {
#if !__has_feature(objc_arc)
        [(id)client release];
#endif
    }
#else
    return NO;
#endif
}

BOOL UCChargeToFullAvailable(BOOL charging) { return UCChargeToFull(charging, NO); }
BOOL UCRequestChargeToFull(BOOL charging) { return UCChargeToFull(charging, YES); }
