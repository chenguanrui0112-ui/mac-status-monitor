#import "ChargingSupport.h"
#import <dlfcn.h>
#import <objc/runtime.h>

// PowerUI isn't public SDK. Check the ABI of each operation separately so an
// unrelated change to a status query cannot disable the native one-time action.
@protocol EdisonSmartCharge <NSObject>
- (instancetype)initWithClientName:(NSString *)name;
- (unsigned char)getMCLLimitWithError:(NSError **)error;
- (NSUInteger)isMCLCurrentlyEnabled:(NSError **)error;
- (BOOL)temporarilyDisableMCL:(NSError **)error;
- (BOOL)temporarilyEnableCharging:(NSError **)error;
@end

static BOOL matches(Class cls, SEL selector, const char *expected) {
    Method method = class_getInstanceMethod(cls, selector);
    return method && strcmp(method_getTypeEncoding(method), expected) == 0;
}

static id<EdisonSmartCharge> chargeClient(void) {
    static Class client;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (!dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LOCAL | RTLD_LAZY)) return;
        Class cls = NSClassFromString(@"PowerUISmartChargeClient");
        if (cls && matches(cls, @selector(initWithClientName:), "@24@0:8@16")) client = cls;
    });
    if (!client) return nil;
    return [(id<EdisonSmartCharge>)[client alloc] initWithClientName:@"edison"];
}

EdisonChargePolicy EdisonReadChargePolicy(void) {
    EdisonChargePolicy policy = {0, NO};
    @autoreleasepool {
        @try {
            id<EdisonSmartCharge> client = chargeClient();
            if (!client || !matches([client class], @selector(getMCLLimitWithError:), "C24@0:8^@16")) return policy;
            NSError *error = nil;
            unsigned char limit = [client getMCLLimitWithError:&error];
            if (error || !limit || limit > 100) return policy;
            policy.limit = limit;
            // On macOS 27 a temporary override is mode 3 with an effective
            // ceiling of 100. A regular 100% setting alone isn't an override.
            if (limit == 100 && matches([client class], @selector(isMCLCurrentlyEnabled:), "Q24@0:8^@16")) {
                NSUInteger mode = [client isMCLCurrentlyEnabled:&error];
                policy.temporarilyDisabled = !error && mode == 3;
            }
        } @catch (NSException *exception) {
            return policy;
        }
    }
    return policy;
}

EdisonChargeResult EdisonRequestFullCharge(BOOL manualLimit) {
    @autoreleasepool {
        @try {
            id<EdisonSmartCharge> client = chargeClient();
            SEL action = manualLimit ? @selector(temporarilyDisableMCL:) : @selector(temporarilyEnableCharging:);
            if (!client || !matches([client class], action, "B24@0:8^@16")) return EdisonChargeResultUnavailable;

            // A manual charge limit and an Optimized Battery Charging hold use
            // different temporary actions. Never set a new persistent limit.
            NSError *error = nil;
            BOOL accepted = manualLimit ? [client temporarilyDisableMCL:&error]
                                        : [client temporarilyEnableCharging:&error];
            return accepted && !error ? EdisonChargeResultRequested : EdisonChargeResultFailed;
        } @catch (NSException *exception) {
            return EdisonChargeResultUnavailable;
        }
    }
}
