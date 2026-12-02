// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

#import "include/CSystemBridge.h"

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/lock.h>

// Runtime-resolved private CoreGraphics virtual display interfaces.
// Types match the verified Objective-C runtime method encodings on macOS 14–26:
//   uint32_t ('I'), double ('d'), CGSize ('{CGSize=dd}'), CGPoint ('{CGPoint=dd}').
@interface MSVirtualDisplayModeSPI : NSObject
@property (readonly, nonatomic) double refreshRate;
@property (readonly, nonatomic) uint32_t width;
@property (readonly, nonatomic) uint32_t height;
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)refreshRate;
@end

@interface MSVirtualDisplaySettingsSPI : NSObject
@property (nonatomic) uint32_t hiDPI;
@property (strong, nonatomic) NSArray *modes;
@property (nonatomic) uint32_t rotation;
@end

@interface MSVirtualDisplayDescriptorSPI : NSObject
@property (strong, nonatomic) dispatch_queue_t queue;
@property (strong, nonatomic) dispatch_queue_t dispatchQueue;
@property (strong, nonatomic) NSString *name;
@property (nonatomic) uint32_t maxPixelsWide;
@property (nonatomic) uint32_t maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) uint32_t productID;
@property (nonatomic) uint32_t vendorID;
@property (nonatomic) uint32_t serialNum;
@property (nonatomic) uint32_t serialNumber;
@property (nonatomic) CGPoint redPrimary;
@property (nonatomic) CGPoint greenPrimary;
@property (nonatomic) CGPoint bluePrimary;
@property (nonatomic) CGPoint whitePoint;
@property (copy, nonatomic) void (^terminationHandler)(id display, id error);
@end

@interface MSVirtualDisplaySPI : NSObject
@property (readonly, nonatomic) uint32_t displayID;
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@end

@interface MacSuiteVirtualDisplayBox : NSObject {
@public
    os_unfair_lock _lock;
    BOOL _invalidated;
    MacSuiteVirtualDisplayTerminationCallback _callback;
    uint64_t _token;
    uint32_t _displayID;
}
@property (strong, nonatomic) id display;
@property (strong, nonatomic) dispatch_queue_t queue;
@end

@implementation MacSuiteVirtualDisplayBox
- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _invalidated = NO;
        _callback = NULL;
        _token = 0;
        _displayID = 0;
    }
    return self;
}
@end

static BOOL ms_resolve_classes(Class *outDisplay, Class *outDescriptor, Class *outMode, Class *outSettings) {
    Class cDisplay = NSClassFromString(@"CGVirtualDisplay");
    Class cDescriptor = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class cMode = NSClassFromString(@"CGVirtualDisplayMode");
    Class cSettings = NSClassFromString(@"CGVirtualDisplaySettings");
    if (!cDisplay || !cDescriptor || !cMode || !cSettings) {
        return NO;
    }
    if (![cDisplay instancesRespondToSelector:@selector(initWithDescriptor:)] ||
        ![cDisplay instancesRespondToSelector:@selector(applySettings:)] ||
        ![cDisplay instancesRespondToSelector:@selector(displayID)]) {
        return NO;
    }
    if (![cDescriptor instancesRespondToSelector:@selector(setName:)] ||
        ![cDescriptor instancesRespondToSelector:@selector(setMaxPixelsWide:)] ||
        ![cDescriptor instancesRespondToSelector:@selector(setMaxPixelsHigh:)] ||
        ![cDescriptor instancesRespondToSelector:@selector(setSizeInMillimeters:)]) {
        return NO;
    }
    if (![cMode instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)]) {
        return NO;
    }
    if (![cSettings instancesRespondToSelector:@selector(setHiDPI:)] ||
        ![cSettings instancesRespondToSelector:@selector(setModes:)]) {
        return NO;
    }
    if (outDisplay) *outDisplay = cDisplay;
    if (outDescriptor) *outDescriptor = cDescriptor;
    if (outMode) *outMode = cMode;
    if (outSettings) *outSettings = cSettings;
    return YES;
}

static NSArray *ms_build_modes(Class modeCls, const MacSuiteVirtualDisplayModeSpec *specs, int32_t count) {
    if (!specs || count <= 0) {
        return @[];
    }
    int32_t clamped = count > 256 ? 256 : count;
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:(NSUInteger)clamped];
    for (int32_t i = 0; i < clamped; i++) {
        uint32_t w = specs[i].width;
        uint32_t h = specs[i].height;
        double hz = specs[i].refresh_rate;
        if (w < 320 || h < 200 || !(hz >= 24.0 && hz <= 240.0)) {
            continue;
        }
        @try {
            id mode = [(MSVirtualDisplayModeSPI *)[modeCls alloc] initWithWidth:w height:h refreshRate:hz];
            if (mode) {
                [result addObject:mode];
            }
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    return result;
}

static id ms_build_settings(Class settingsCls, Class modeCls, bool hi_dpi, uint32_t rotation,
                            const MacSuiteVirtualDisplayModeSpec *specs, int32_t count) {
    NSArray *modes = ms_build_modes(modeCls, specs, count);
    if (modes.count == 0) {
        return nil;
    }
    @try {
        id settings = [[settingsCls alloc] init];
        if (!settings) return nil;
        [(MSVirtualDisplaySettingsSPI *)settings setHiDPI:(hi_dpi ? 1U : 0U)];
        [(MSVirtualDisplaySettingsSPI *)settings setModes:modes];
        if ([settings respondsToSelector:@selector(setRotation:)]) {
            uint32_t normalizedRot = (rotation == 90 || rotation == 180 || rotation == 270) ? rotation : 0;
            [(MSVirtualDisplaySettingsSPI *)settings setRotation:normalizedRot];
        }
        return settings;
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

bool macsuite_virtual_display_is_supported(void) {
    @autoreleasepool {
        return ms_resolve_classes(NULL, NULL, NULL, NULL) ? true : false;
    }
}

MacSuiteVirtualDisplayRef macsuite_virtual_display_create(
    const MacSuiteVirtualDisplayConfig *config,
    MacSuiteVirtualDisplayTerminationCallback termination_cb,
    uint64_t termination_token,
    uint32_t *out_display_id) {
    if (out_display_id) {
        *out_display_id = 0;
    }
    if (!config || !config->modes || config->mode_count <= 0) {
        return NULL;
    }

    @autoreleasepool {
        Class cDisplay = Nil, cDescriptor = Nil, cMode = Nil, cSettings = Nil;
        if (!ms_resolve_classes(&cDisplay, &cDescriptor, &cMode, &cSettings)) {
            return NULL;
        }

        id settings = ms_build_settings(cSettings, cMode, config->hi_dpi, config->rotation,
                                        config->modes, config->mode_count);
        if (!settings) {
            return NULL;
        }

        MacSuiteVirtualDisplayBox *box = [[MacSuiteVirtualDisplayBox alloc] init];
        box->_callback = termination_cb;
        box->_token = termination_token;
        box.queue = dispatch_queue_create("com.wmyung.macsuite.virtual-display", DISPATCH_QUEUE_SERIAL);

        @try {
            id descriptor = [[cDescriptor alloc] init];
            if (!descriptor) {
                return NULL;
            }
            MSVirtualDisplayDescriptorSPI *d = (MSVirtualDisplayDescriptorSPI *)descriptor;

            NSString *displayName = (config->name && config->name[0] != '\0')
                ? [NSString stringWithUTF8String:config->name]
                : @"MacSuite Virtual Display";
            if (!displayName) {
                displayName = @"MacSuite Virtual Display";
            }

            d.name = displayName;
            d.maxPixelsWide = config->max_pixels_wide;
            d.maxPixelsHigh = config->max_pixels_high;
            d.sizeInMillimeters = CGSizeMake(config->width_mm > 50.0 ? config->width_mm : 600.0,
                                             config->height_mm > 50.0 ? config->height_mm : 340.0);

            if ([descriptor respondsToSelector:@selector(setVendorID:)]) {
                d.vendorID = config->vendor_id;
            }
            if ([descriptor respondsToSelector:@selector(setProductID:)]) {
                d.productID = config->product_id;
            }
            if ([descriptor respondsToSelector:@selector(setSerialNum:)]) {
                d.serialNum = config->serial_number;
            } else if ([descriptor respondsToSelector:@selector(setSerialNumber:)]) {
                d.serialNumber = config->serial_number;
            }
            if ([descriptor respondsToSelector:@selector(setDispatchQueue:)]) {
                d.dispatchQueue = box.queue;
            } else if ([descriptor respondsToSelector:@selector(setQueue:)]) {
                d.queue = box.queue;
            }

            // Standard sRGB chromaticity primaries so color profiles stay clean over remote encoders.
            if ([descriptor respondsToSelector:@selector(setRedPrimary:)]) {
                d.redPrimary = CGPointMake(0.64, 0.33);
            }
            if ([descriptor respondsToSelector:@selector(setGreenPrimary:)]) {
                d.greenPrimary = CGPointMake(0.30, 0.60);
            }
            if ([descriptor respondsToSelector:@selector(setBluePrimary:)]) {
                d.bluePrimary = CGPointMake(0.15, 0.06);
            }
            if ([descriptor respondsToSelector:@selector(setWhitePoint:)]) {
                d.whitePoint = CGPointMake(0.3127, 0.3290);
            }

            if ([descriptor respondsToSelector:@selector(setTerminationHandler:)]) {
                __weak MacSuiteVirtualDisplayBox *weakBox = box;
                d.terminationHandler = ^(id terminatedDisplay, id error) {
                    (void)terminatedDisplay;
                    (void)error;
                    MacSuiteVirtualDisplayBox *strongBox = weakBox;
                    if (!strongBox) return;
                    MacSuiteVirtualDisplayTerminationCallback cb = NULL;
                    uint64_t token = 0;
                    uint32_t did = 0;
                    os_unfair_lock_lock(&strongBox->_lock);
                    if (!strongBox->_invalidated) {
                        cb = strongBox->_callback;
                        token = strongBox->_token;
                        did = strongBox->_displayID;
                    }
                    os_unfair_lock_unlock(&strongBox->_lock);
                    if (cb) {
                        cb(token, did);
                    }
                };
            }

            id display = [(MSVirtualDisplaySPI *)[cDisplay alloc] initWithDescriptor:descriptor];
            if (!display) {
                return NULL;
            }

            uint32_t did = [(MSVirtualDisplaySPI *)display displayID];
            if (did == 0) {
                // Invalidate before releasing so terminationHandler never fires for a failed init.
                os_unfair_lock_lock(&box->_lock);
                box->_invalidated = YES;
                box->_callback = NULL;
                os_unfair_lock_unlock(&box->_lock);
                display = nil;
                return NULL;
            }

            os_unfair_lock_lock(&box->_lock);
            box->_displayID = did;
            box.display = display;
            os_unfair_lock_unlock(&box->_lock);

            BOOL applied = [(MSVirtualDisplaySPI *)display applySettings:settings];
            if (!applied) {
                // Swap display out under lock, then release outside lock to prevent re-entrant lock traps.
                id toRelease = nil;
                os_unfair_lock_lock(&box->_lock);
                box->_invalidated = YES;
                box->_callback = NULL;
                toRelease = box.display;
                box.display = nil;
                os_unfair_lock_unlock(&box->_lock);
                toRelease = nil;
                display = nil;
                return NULL;
            }

            if (out_display_id) {
                *out_display_id = did;
            }
            return (__bridge_retained MacSuiteVirtualDisplayRef)box;
        } @catch (NSException *exception) {
            (void)exception;
            id toRelease = nil;
            os_unfair_lock_lock(&box->_lock);
            box->_invalidated = YES;
            box->_callback = NULL;
            toRelease = box.display;
            box.display = nil;
            os_unfair_lock_unlock(&box->_lock);
            toRelease = nil;
            return NULL;
        }
    }
}

bool macsuite_virtual_display_apply_settings(
    MacSuiteVirtualDisplayRef ref,
    bool hi_dpi,
    uint32_t rotation,
    const MacSuiteVirtualDisplayModeSpec *modes,
    int32_t mode_count) {
    if (!ref || !modes || mode_count <= 0) {
        return false;
    }
    @autoreleasepool {
        Class cMode = Nil, cSettings = Nil;
        if (!ms_resolve_classes(NULL, NULL, &cMode, &cSettings)) {
            return false;
        }
        id settings = ms_build_settings(cSettings, cMode, hi_dpi, rotation, modes, mode_count);
        if (!settings) {
            return false;
        }

        MacSuiteVirtualDisplayBox *box = (__bridge MacSuiteVirtualDisplayBox *)ref;
        id display = nil;
        os_unfair_lock_lock(&box->_lock);
        if (!box->_invalidated) {
            display = box.display;
        }
        os_unfair_lock_unlock(&box->_lock);
        if (!display) {
            return false;
        }

        @try {
            return [(MSVirtualDisplaySPI *)display applySettings:settings] ? true : false;
        } @catch (NSException *exception) {
            (void)exception;
            return false;
        }
    }
}

uint32_t macsuite_virtual_display_get_id(MacSuiteVirtualDisplayRef ref) {
    if (!ref) return 0;
    MacSuiteVirtualDisplayBox *box = (__bridge MacSuiteVirtualDisplayBox *)ref;
    uint32_t did = 0;
    os_unfair_lock_lock(&box->_lock);
    if (!box->_invalidated) {
        did = box->_displayID;
    }
    os_unfair_lock_unlock(&box->_lock);
    return did;
}

void macsuite_virtual_display_destroy(MacSuiteVirtualDisplayRef ref) {
    if (!ref) return;
    @autoreleasepool {
        MacSuiteVirtualDisplayBox *box = (__bridge_transfer MacSuiteVirtualDisplayBox *)ref;
        // CRITICAL: Never release CGVirtualDisplay while holding os_unfair_lock;
        // teardown may invoke terminationHandler synchronously on the same thread.
        id toRelease = nil;
        os_unfair_lock_lock(&box->_lock);
        box->_invalidated = YES;
        box->_callback = NULL;
        box->_displayID = 0;
        toRelease = box.display;
        box.display = nil;
        os_unfair_lock_unlock(&box->_lock);

        @try {
            toRelease = nil;
        } @catch (NSException *exception) {
            (void)exception;
        }
        box = nil;
    }
}
