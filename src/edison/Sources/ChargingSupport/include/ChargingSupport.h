#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, EdisonChargeResult) {
    EdisonChargeResultUnavailable,
    EdisonChargeResultNotAllowed,
    EdisonChargeResultRequested,
    EdisonChargeResultFailed
};

typedef struct {
    NSUInteger limit; // The effective limit, or zero when unavailable.
    BOOL temporarilyDisabled;
} EdisonChargePolicy;

EdisonChargePolicy EdisonReadChargePolicy(void);
EdisonChargeResult EdisonRequestFullCharge(BOOL manualLimit);
