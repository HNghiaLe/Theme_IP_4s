// LockMusicCard18 - Standalone iOS 18 Frosted Glass Lock Screen Music Card for iOS 6
// Target: iOS 6.0+ (armv7 / iPhone 4S 320x480pt) | SpringBoard only | ARC | Zero Obj-C literals
// Extracted from LockMusic18: keeps stock iOS 6 Lock Screen (Clock, Status Bar, Slide to Unlock,
// Notifications, Passcode) intact while keeping Lock Screen wallpaper visible during charging
// (suppressing stock black charging screen / giant green battery) and replacing media controls
// / giant album art with the modern frosted glass Now Playing card and tap-to-expand mode.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Accelerate/Accelerate.h>
#import <MediaPlayer/MediaPlayer.h>
#import <dlfcn.h>
#import <math.h>

// ============================================================================
// Private SpringBoard & MediaRemote Declarations
// ============================================================================
@interface SBApplication : NSObject
- (NSString *)displayIdentifier;
@end

@interface SBMediaController : NSObject
+ (id)sharedInstance;
- (BOOL)isPlaying;
- (BOOL)hasTrack;
- (BOOL)togglePlayPause;
- (BOOL)play;
- (BOOL)pause;
- (BOOL)changeTrack:(int)direction;
- (NSString *)nowPlayingTitle;
- (NSString *)nowPlayingArtist;
- (NSString *)nowPlayingAlbum;
- (SBApplication *)nowPlayingApplication;
- (NSDictionary *)_nowPlayingInfo;
- (void)_nowPlayingInfoChanged;
- (void)_nowPlayingAppIsPlayingDidChange;
- (float)volume;
- (void)setVolume:(float)volume;
- (BOOL)toggleShuffle;
@end

@interface SBAwayDateView : UIView
- (void)setTitle:(NSString *)title;
@end

@interface SBHUDController : NSObject
- (void)presentHUDView:(id)hud;
- (void)presentHUDView:(id)hud autoDismissWithDelay:(double)delay;
@end

@interface VolumeControl : NSObject
- (void)increaseVolume;
- (void)decreaseVolume;
- (void)handleVolumeEvent:(void *)event;
- (void)_presentVolumeHUDWithMode:(int)mode volume:(float)volume;
@end

static CFAbsoluteTime gLMC18SuppressVolumeHUDUntil = 0.0;

static BOOL LMC18IsVolumeHUDView(id hud) {
    if (!hud) return NO;
    NSString *cls = NSStringFromClass([hud class]);
    if (!cls) return NO;
    return ([cls rangeOfString:@"Volume" options:NSCaseInsensitiveSearch].location != NSNotFound);
}

@interface SBAwayChargingView : UIView
+ (BOOL)shouldShowDeviceBattery;
+ (BOOL)shouldShowHeadsetBattery;
- (void)addChargingView;
- (void)hideChargingView;
- (void)addHeadsetChargingView;
- (void)hideHeadsetChargingView;
- (void)updateInterface:(BOOL)force;
@end

@interface SBBatteryChargingView : UIView
@end

static BOOL LMC18IsChargingView(UIView *view) {
    if (!view) return NO;
    NSString *cls = NSStringFromClass([view class]);
    if (!cls || [cls hasPrefix:@"LMC18"]) return NO;
    return ([cls rangeOfString:@"ChargingView" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [cls rangeOfString:@"BatteryCharging" options:NSCaseInsensitiveSearch].location != NSNotFound);
}

@interface SBAwayView : UIView
- (UIView *)lockBar;
- (UIView *)controlsView;
- (void)setShowingMediaControls:(BOOL)showing;
- (BOOL)showingMediaControls;
- (void)showNowPlayingArt:(BOOL)show;
- (void)updateNowPlayingArt;
- (void)lockBarUnlocked:(id)lockBar;
- (id)bulletinView;
- (BOOL)shouldShowChargingView;
- (BOOL)isShowingChargingView;
- (void)addChargingView;
- (void)showChargingView;
- (void)showChargingView:(BOOL)show animated:(BOOL)animated;
- (void)hideChargingView;
- (void)updateChargingView;
@end

@interface TPBottomLockBar : UIView
- (void)unlock;
@end

@interface SBAwayLockBar : TPBottomLockBar
- (void)unlock;
@end

@interface SBNowPlayingArtView : UIView
- (void)setAlbumArtImage:(UIImage *)image maxSize:(CGSize)maxSize;
@end

@interface SBAwayController : NSObject
+ (id)sharedAwayController;
+ (id)sharedAwayControllerIfExists;
- (SBAwayView *)awayView;
- (BOOL)isLocked;
- (BOOL)isDimmed;
- (void)lock;
- (void)frontLocked:(BOOL)locked animate:(BOOL)animate automatically:(BOOL)automatically;
- (void)undimScreen;
- (void)undimScreenWithDuration:(float)duration;
- (void)dimScreen:(BOOL)dim;
- (void)restartDimTimer:(float)duration;
- (void)unlockWithSound:(BOOL)sound;
- (void)unlockWithSound:(BOOL)sound isAutoUnlock:(BOOL)autoUnlock;
- (void)unlockWithSound:(BOOL)sound alertDisplay:(id)alert;
- (void)_unlockWithSound:(BOOL)sound isAutoUnlock:(BOOL)autoUnlock;
- (void)_unlockWithSound:(BOOL)sound isAutoUnlock:(BOOL)autoUnlock unlockType:(int)type;
- (void)_unlockWithSound:(BOOL)sound isAutoUnlock:(BOOL)autoUnlock unlockSource:(int)source;
- (void)_finishedUnlockAttemptWithStatus:(BOOL)status;
- (void)deviceLockViewCancelButtonPressed:(id)lockView;
- (void)enableLockScreenBundleWithName:(NSString *)name activationContext:(id)ctx;
- (void)activatePluginWithName:(NSString *)name;
@end

typedef void (*LMC18MRSetElapsedTimeFn)(double elapsedTime);
static void LMC18TryMediaRemoteSetElapsedTime(double seconds) {
    static BOOL resolved = NO;
    static LMC18MRSetElapsedTimeFn fn = NULL;
    if (!resolved) {
        resolved = YES;
        void *handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        if (handle) {
            fn = (LMC18MRSetElapsedTimeFn)dlsym(handle, "MRMediaRemoteSetElapsedTime");
        }
    }
    if (fn) fn(seconds);
}

// ============================================================================
// Fluid Animation Curves & Helpers
// ============================================================================
static void LMC18FluidAnimate(NSTimeInterval duration,
                              void (^animations)(void),
                              void (^completion)(BOOL finished)) {
    [CATransaction begin];
    [CATransaction setAnimationTimingFunction:
        [CAMediaTimingFunction functionWithControlPoints:0.20f :0.96f :0.30f :1.0f]];
    [UIView animateWithDuration:duration
                          delay:0.0
                        options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState)
                     animations:animations
                     completion:completion];
    [CATransaction commit];
}

static void LMC18SmoothAnimate(NSTimeInterval duration,
                               void (^animations)(void),
                               void (^completion)(BOOL finished)) {
    [CATransaction begin];
    [CATransaction setAnimationTimingFunction:
        [CAMediaTimingFunction functionWithControlPoints:0.25f :0.90f :0.35f :1.0f]];
    [UIView animateWithDuration:duration
                          delay:0.0
                        options:(UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState)
                     animations:animations
                     completion:completion];
    [CATransaction commit];
}

static void LMC18RestartLockScreenDimTimer(void) {
    Class acCls = NSClassFromString(@"SBAwayController");
    if (acCls && [acCls respondsToSelector:@selector(sharedAwayControllerIfExists)]) {
        SBAwayController *ac = [acCls sharedAwayControllerIfExists];
        if (ac && [ac respondsToSelector:@selector(restartDimTimer:)]) {
            [ac restartDimTimer:10.0f];
        }
    }
}

static NSString *LMC18FormatTime(double seconds, BOOL negative) {
    if (!isfinite(seconds) || seconds < 0.0) seconds = 0.0;
    NSInteger total = (NSInteger)floor(seconds + 0.5);
    NSInteger mins = total / 60;
    NSInteger secs = total % 60;
    if (mins >= 60) {
        NSInteger hrs = mins / 60;
        mins = mins % 60;
        return [NSString stringWithFormat:@"%s%ld:%02ld:%02ld",
                negative ? "-" : "", (long)hrs, (long)mins, (long)secs];
    }
    return [NSString stringWithFormat:@"%s%ld:%02ld",
            negative ? "-" : "", (long)mins, (long)secs];
}

// ============================================================================
// Ultra-Fast 2-Pass Opaque vImage Frosted Blur (2.5ms on iPhone 4S)
// ============================================================================
static UIImage *LMC18BlurBuffer(void *inBuf, void *outBuf, size_t width, size_t height, size_t bytesPerRow, uint32_t kernel) {
    vImage_Buffer src = { inBuf, height, width, bytesPerRow };
    vImage_Buffer dst = { outBuf, height, width, bytesPerRow };

    vImage_Error err = vImageBoxConvolve_ARGB8888(&src, &dst, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
    if (err == kvImageNoError) {
        err = vImageBoxConvolve_ARGB8888(&dst, &src, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
    }

    UIImage *result = nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (cs) {
        CGContextRef outCtx = CGBitmapContextCreate(inBuf, width, height, 8, bytesPerRow, cs,
                                                    kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
        if (outCtx) {
            CGImageRef imgRef = CGBitmapContextCreateImage(outCtx);
            if (imgRef) {
                result = [UIImage imageWithCGImage:imgRef];
                CGImageRelease(imgRef);
            }
            CGContextRelease(outCtx);
        }
        CGColorSpaceRelease(cs);
    }
    return result;
}

static UIImage *LMC18BlurredImageFromImage(UIImage *image, CGSize targetAspect) {
    if (!image) return nil;
    CGFloat aspect = (targetAspect.width > 1.0f) ? (targetAspect.height / targetAspect.width) : 1.5f;
    size_t width = 56;
    size_t height = (size_t)MAX(56.0f, floorf((float)(56.0f * aspect)));
    size_t bytesPerRow = width * 4;
    size_t bufSize = bytesPerRow * height;

    void *inBuf = calloc(1, bufSize);
    void *outBuf = malloc(bufSize);
    if (!inBuf || !outBuf) {
        if (inBuf) free(inBuf);
        if (outBuf) free(outBuf);
        return nil;
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(inBuf, width, height, 8, bytesPerRow, cs,
                                             kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    if (!ctx) {
        if (cs) CGColorSpaceRelease(cs);
        free(inBuf);
        free(outBuf);
        return nil;
    }

    CGContextSetRGBFillColor(ctx, 0.08f, 0.08f, 0.11f, 1.0f);
    CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, (CGFloat)width, (CGFloat)height));
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);

    CGSize imgSz = image.size;
    CGFloat drawW = (CGFloat)width;
    CGFloat drawH = (CGFloat)height;
    CGFloat drawX = 0.0f;
    CGFloat drawY = 0.0f;
    if (imgSz.width > 0.0f && imgSz.height > 0.0f) {
        CGFloat scale = MAX((CGFloat)width / imgSz.width, (CGFloat)height / imgSz.height);
        drawW = imgSz.width * scale;
        drawH = imgSz.height * scale;
        drawX = ((CGFloat)width - drawW) * 0.5f;
        drawY = ((CGFloat)height - drawH) * 0.5f;
    }
    CGContextDrawImage(ctx, CGRectMake(drawX, drawY, drawW, drawH), image.CGImage);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);

    UIImage *res = LMC18BlurBuffer(inBuf, outBuf, width, height, bytesPerRow, 13);
    free(inBuf);
    free(outBuf);
    return res;
}

static BOOL LMC18IsStockOverlayViewForSnapshot(UIView *view) {
    if (!view) return NO;
    NSString *cls = NSStringFromClass([view class]);
    if (!cls || [cls hasPrefix:@"LMC18"]) return NO;
    if ([cls rangeOfString:@"AwayDateView" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"TPLCDView" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"TopBar" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"LockBar" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"NowPlayingArt" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"AlbumArt" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"ChargingView" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"BatteryCharging" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"BulletinList" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"DeviceLockView" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"Passcode" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return NO;
}

static UIImage *LMC18BlurredLockWallpaper(SBAwayView *awayView, UIView *hideContainer, UIView *hideExpanded) {
    UIView *sourceView = awayView ? (awayView.window ? awayView.window : awayView) : nil;
    if (!sourceView) return nil;
    CGSize srcSize = sourceView.bounds.size;
    if (srcSize.width < 100.0f || srcSize.height < 100.0f) return nil;

    NSMutableArray *hiddenViews = [NSMutableArray array];
    if (hideContainer && !hideContainer.hidden) {
        [hiddenViews addObject:hideContainer];
        hideContainer.hidden = YES;
    }
    if (hideExpanded && !hideExpanded.hidden) {
        [hiddenViews addObject:hideExpanded];
        hideExpanded.hidden = YES;
    }
    for (UIView *sub in awayView.subviews) {
        if (sub == hideContainer || sub == hideExpanded) continue;
        if (!sub.hidden && LMC18IsStockOverlayViewForSnapshot(sub)) {
            [hiddenViews addObject:sub];
            sub.hidden = YES;
        }
    }

    size_t width = 56;
    size_t height = (size_t)MAX(56.0f, floorf((float)(56.0f * (srcSize.height / srcSize.width))));
    size_t bytesPerRow = width * 4;
    size_t bufSize = bytesPerRow * height;

    void *inBuf = calloc(1, bufSize);
    void *outBuf = malloc(bufSize);
    UIImage *res = nil;

    if (inBuf && outBuf) {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        if (cs) {
            CGContextRef ctx = CGBitmapContextCreate(inBuf, width, height, 8, bytesPerRow, cs,
                                                     kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
            if (ctx) {
                CGContextSetRGBFillColor(ctx, 0.08f, 0.09f, 0.12f, 1.0f);
                CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, (CGFloat)width, (CGFloat)height));
                CGContextTranslateCTM(ctx, 0.0f, (CGFloat)height);
                CGContextScaleCTM(ctx, (CGFloat)width / srcSize.width, -((CGFloat)height / srcSize.height));
                [sourceView.layer renderInContext:ctx];
                CGContextRelease(ctx);
                res = LMC18BlurBuffer(inBuf, outBuf, width, height, bytesPerRow, 13);
            }
            CGColorSpaceRelease(cs);
        }
    }

    if (inBuf) free(inBuf);
    if (outBuf) free(outBuf);

    for (UIView *v in hiddenViews) {
        v.hidden = NO;
    }
    return res;
}

static UIColor *LMC18AverageColorFromImage(UIImage *image) {
    if (!image || !image.CGImage) return [UIColor colorWithWhite:0.12f alpha:1.0f];
    unsigned char rgba[4] = { 24, 24, 30, 255 };
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) return [UIColor colorWithWhite:0.12f alpha:1.0f];
    CGContextRef ctx = CGBitmapContextCreate(rgba, 1, 1, 8, 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    if (ctx) {
        CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
        CGContextDrawImage(ctx, CGRectMake(0.0f, 0.0f, 1.0f, 1.0f), image.CGImage);
        CGContextRelease(ctx);
    }
    CGColorSpaceRelease(cs);
    return [UIColor colorWithRed:((CGFloat)rgba[0] / 255.0f)
                           green:((CGFloat)rgba[1] / 255.0f)
                            blue:((CGFloat)rgba[2] / 255.0f)
                           alpha:1.0f];
}

// ============================================================================
// Crisp Retina @2x CoreGraphics Vector Icons
// ============================================================================
static UIImage *LMC18PlayIconImage(void) {
    static UIImage *img = nil;
    if (img) return img;
    CGSize sz = CGSizeMake(20.0f, 22.0f);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineWidth(ctx, 2.0f);

    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, 4.0f, 2.5f);
    CGPathAddLineToPoint(path, NULL, 17.5f, 11.0f);
    CGPathAddLineToPoint(path, NULL, 4.0f, 19.5f);
    CGPathCloseSubpath(path);
    CGContextAddPath(ctx, path);
    CGContextDrawPath(ctx, kCGPathFillStroke);
    CGPathRelease(path);

    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

static UIImage *LMC18PauseIconImage(void) {
    static UIImage *img = nil;
    if (img) return img;
    CGSize sz = CGSizeMake(20.0f, 22.0f);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0.0f);
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3.0f, 2.5f, 5.2f, 17.0f) cornerRadius:1.8f] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(11.8f, 2.5f, 5.2f, 17.0f) cornerRadius:1.8f] fill];
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

static UIImage *LMC18DoubleTriangleIcon(BOOL forward) {
    CGSize sz = CGSizeMake(24.0f, 16.0f);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineWidth(ctx, 1.8f);

    if (forward) {
        CGMutablePathRef p1 = CGPathCreateMutable();
        CGPathMoveToPoint(p1, NULL, 2.5f, 2.5f);
        CGPathAddLineToPoint(p1, NULL, 11.5f, 8.0f);
        CGPathAddLineToPoint(p1, NULL, 2.5f, 13.5f);
        CGPathCloseSubpath(p1);
        CGContextAddPath(ctx, p1);
        CGContextDrawPath(ctx, kCGPathFillStroke);
        CGPathRelease(p1);

        CGMutablePathRef p2 = CGPathCreateMutable();
        CGPathMoveToPoint(p2, NULL, 12.5f, 2.5f);
        CGPathAddLineToPoint(p2, NULL, 21.5f, 8.0f);
        CGPathAddLineToPoint(p2, NULL, 12.5f, 13.5f);
        CGPathCloseSubpath(p2);
        CGContextAddPath(ctx, p2);
        CGContextDrawPath(ctx, kCGPathFillStroke);
        CGPathRelease(p2);
    } else {
        CGMutablePathRef p1 = CGPathCreateMutable();
        CGPathMoveToPoint(p1, NULL, 11.5f, 2.5f);
        CGPathAddLineToPoint(p1, NULL, 2.5f, 8.0f);
        CGPathAddLineToPoint(p1, NULL, 11.5f, 13.5f);
        CGPathCloseSubpath(p1);
        CGContextAddPath(ctx, p1);
        CGContextDrawPath(ctx, kCGPathFillStroke);
        CGPathRelease(p1);

        CGMutablePathRef p2 = CGPathCreateMutable();
        CGPathMoveToPoint(p2, NULL, 21.5f, 2.5f);
        CGPathAddLineToPoint(p2, NULL, 12.5f, 8.0f);
        CGPathAddLineToPoint(p2, NULL, 21.5f, 13.5f);
        CGPathCloseSubpath(p2);
        CGContextAddPath(ctx, p2);
        CGContextDrawPath(ctx, kCGPathFillStroke);
        CGPathRelease(p2);
    }

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

static UIImage *LMC18PrevIconImage(void) {
    static UIImage *img = nil;
    if (!img) img = LMC18DoubleTriangleIcon(NO);
    return img;
}

static UIImage *LMC18NextIconImage(void) {
    static UIImage *img = nil;
    if (!img) img = LMC18DoubleTriangleIcon(YES);
    return img;
}

static UIImage *LMC18ShuffleIconImage(void) {
    static UIImage *img = nil;
    if (img) return img;
    CGSize sz = CGSizeMake(20.0f, 16.0f);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineWidth(ctx, 1.55f);

    // Path 1: bottom-left -> top-right crossing curve
    CGMutablePathRef p1 = CGPathCreateMutable();
    CGPathMoveToPoint(p1, NULL, 2.0f, 12.0f);
    CGPathAddLineToPoint(p1, NULL, 5.2f, 12.0f);
    CGPathAddCurveToPoint(p1, NULL, 8.6f, 12.0f, 9.6f, 4.0f, 13.0f, 4.0f);
    CGPathAddLineToPoint(p1, NULL, 17.2f, 4.0f);
    CGContextAddPath(ctx, p1);
    CGContextStrokePath(ctx);
    CGPathRelease(p1);

    // Top-right arrowhead
    CGMutablePathRef a1 = CGPathCreateMutable();
    CGPathMoveToPoint(a1, NULL, 14.6f, 1.8f);
    CGPathAddLineToPoint(a1, NULL, 17.5f, 4.0f);
    CGPathAddLineToPoint(a1, NULL, 14.6f, 6.2f);
    CGContextAddPath(ctx, a1);
    CGContextStrokePath(ctx);
    CGPathRelease(a1);

    // Path 2: top-left -> bottom-right crossing curve
    CGMutablePathRef p2 = CGPathCreateMutable();
    CGPathMoveToPoint(p2, NULL, 2.0f, 4.0f);
    CGPathAddLineToPoint(p2, NULL, 5.2f, 4.0f);
    CGPathAddCurveToPoint(p2, NULL, 8.6f, 4.0f, 9.6f, 12.0f, 13.0f, 12.0f);
    CGPathAddLineToPoint(p2, NULL, 17.2f, 12.0f);
    CGContextAddPath(ctx, p2);
    CGContextStrokePath(ctx);
    CGPathRelease(p2);

    // Bottom-right arrowhead
    CGMutablePathRef a2 = CGPathCreateMutable();
    CGPathMoveToPoint(a2, NULL, 14.6f, 9.8f);
    CGPathAddLineToPoint(a2, NULL, 17.5f, 12.0f);
    CGPathAddLineToPoint(a2, NULL, 14.6f, 14.2f);
    CGContextAddPath(ctx, a2);
    CGContextStrokePath(ctx);
    CGPathRelease(a2);

    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

static UIImage *LMC18SpeakerIconImage(BOOL loud) {
    static UIImage *loudImg = nil;
    static UIImage *quietImg = nil;
    if (loud && loudImg) return loudImg;
    if (!loud && quietImg) return quietImg;

    CGSize sz = CGSizeMake(18.0f, 16.0f);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineCap(ctx, kCGLineCapRound);

    CGMutablePathRef spk = CGPathCreateMutable();
    CGPathMoveToPoint(spk, NULL, 2.0f, 6.0f);
    CGPathAddLineToPoint(spk, NULL, 5.2f, 6.0f);
    CGPathAddLineToPoint(spk, NULL, 9.0f, 2.8f);
    CGPathAddLineToPoint(spk, NULL, 9.0f, 13.2f);
    CGPathAddLineToPoint(spk, NULL, 5.2f, 10.0f);
    CGPathAddLineToPoint(spk, NULL, 2.0f, 10.0f);
    CGPathCloseSubpath(spk);
    CGContextAddPath(ctx, spk);
    CGContextFillPath(ctx);
    CGPathRelease(spk);

    if (loud) {
        CGContextSetLineWidth(ctx, 1.35f);
        CGContextAddArc(ctx, 9.5f, 8.0f, 3.2f, (CGFloat)(-M_PI * 0.32), (CGFloat)(M_PI * 0.32), 0);
        CGContextStrokePath(ctx);
        CGContextAddArc(ctx, 9.5f, 8.0f, 5.8f, (CGFloat)(-M_PI * 0.36), (CGFloat)(M_PI * 0.36), 0);
        CGContextStrokePath(ctx);
    }

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (loud) {
        loudImg = img;
    } else {
        quietImg = img;
    }
    return img;
}

static UIImage *LMC18PlaceholderArtworkImage(void) {
    static UIImage *img = nil;
    if (img) return img;
    CGSize sz = CGSizeMake(96.0f, 96.0f);
    UIGraphicsBeginImageContextWithOptions(sz, YES, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = { 0.24f, 0.25f, 0.30f, 1.0f, 0.12f, 0.13f, 0.17f, 1.0f };
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(0.0f, 0.0f), CGPointMake(0.0f, sz.height), 0);
    CGGradientRelease(grad);
    CGColorSpaceRelease(cs);

    [[UIColor colorWithWhite:1.0f alpha:0.65f] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(25.0f, 59.0f, 16.0f, 12.0f)] fill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(51.0f, 54.0f, 16.0f, 12.0f)] fill];
    [[UIBezierPath bezierPathWithRect:CGRectMake(38.0f, 27.0f, 3.5f, 36.0f)] fill];
    [[UIBezierPath bezierPathWithRect:CGRectMake(64.0f, 22.0f, 3.5f, 36.0f)] fill];

    CGMutablePathRef beam = CGPathCreateMutable();
    CGPathMoveToPoint(beam, NULL, 38.0f, 27.0f);
    CGPathAddLineToPoint(beam, NULL, 67.5f, 21.5f);
    CGPathAddLineToPoint(beam, NULL, 67.5f, 29.0f);
    CGPathAddLineToPoint(beam, NULL, 38.0f, 34.5f);
    CGPathCloseSubpath(beam);
    CGContextAddPath(ctx, beam);
    CGContextFillPath(ctx);
    CGPathRelease(beam);

    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

// ============================================================================
// Interactive Modern iOS Pill Slider
// ============================================================================
@interface LMC18PillSlider : UIControl
@property (nonatomic, assign) float value;
@property (nonatomic, assign) BOOL isDragging;
@property (nonatomic, strong) UIView *trackView;
@property (nonatomic, strong) UIView *fillView;
@property (nonatomic, copy) void (^onValueCommitted)(float value);
- (void)setValue:(float)value animated:(BOOL)animated;
@end

@implementation LMC18PillSlider

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.exclusiveTouch = YES;
        self.clipsToBounds = NO;

        self.trackView = [[UIView alloc] initWithFrame:CGRectZero];
        self.trackView.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.24f];
        self.trackView.clipsToBounds = YES;
        self.trackView.userInteractionEnabled = NO;
        [self addSubview:self.trackView];

        self.fillView = [[UIView alloc] initWithFrame:CGRectZero];
        self.fillView.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.78f];
        self.fillView.userInteractionEnabled = NO;
        [self.trackView addSubview:self.fillView];
    }
    return self;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect hitBounds = CGRectInset(self.bounds, -4.0f, -6.0f);
    return CGRectContainsPoint(hitBounds, point);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self updateBarGeometry];
}

- (void)updateBarGeometry {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat barH = self.isDragging ? 7.0f : 4.5f;
    CGFloat barY = floorf((float)((h - barH) * 0.5f));
    self.trackView.frame = CGRectMake(0.0f, barY, w, barH);
    self.trackView.layer.cornerRadius = barH * 0.5f;

    CGFloat clamped = MAX(0.0f, MIN(1.0f, self.value));
    self.fillView.frame = CGRectMake(0.0f, 0.0f, w * clamped, barH);
    self.fillView.backgroundColor = [UIColor colorWithWhite:1.0f alpha:(self.isDragging ? 0.96f : 0.78f)];
}

- (void)setValue:(float)value {
    [self setValue:value animated:NO];
}

- (void)setValue:(float)value animated:(BOOL)animated {
    _value = MAX(0.0f, MIN(1.0f, value));
    if (animated) {
        [UIView animateWithDuration:0.12 animations:^{
            [self updateBarGeometry];
        }];
    } else {
        [self updateBarGeometry];
    }
}

- (void)updateValueFromTouch:(UITouch *)touch {
    CGFloat w = MAX(1.0f, self.bounds.size.width);
    CGPoint pt = [touch locationInView:self];
    _value = MAX(0.0f, MIN(1.0f, (float)(pt.x / w)));
    [self updateBarGeometry];
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    LMC18RestartLockScreenDimTimer();
    self.isDragging = YES;
    [UIView animateWithDuration:0.14 animations:^{
        [self updateBarGeometry];
    }];
    [self updateValueFromTouch:touch];
    return YES;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self updateValueFromTouch:touch];
    return YES;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    LMC18RestartLockScreenDimTimer();
    if (touch) [self updateValueFromTouch:touch];
    self.isDragging = NO;
    [UIView animateWithDuration:0.18 animations:^{
        [self updateBarGeometry];
    }];
    if (self.onValueCommitted) {
        self.onValueCommitted(self.value);
    }
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    self.isDragging = NO;
    [UIView animateWithDuration:0.18 animations:^{
        [self updateBarGeometry];
    }];
}

@end

// ============================================================================
// 6-Bar Live Animated Audio Waveform
// ============================================================================
@interface LMC18WaveformView : UIView
@property (nonatomic, strong) NSMutableArray *bars;
@property (nonatomic, strong) NSTimer *animTimer;
@property (nonatomic, assign) BOOL animating;
@property (nonatomic, assign) NSUInteger tick;
- (void)setAnimating:(BOOL)animating;
@end

@implementation LMC18WaveformView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.bars = [NSMutableArray arrayWithCapacity:6];
        for (int i = 0; i < 6; i++) {
            UIView *bar = [[UIView alloc] initWithFrame:CGRectZero];
            bar.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.60f];
            bar.layer.cornerRadius = 1.0f;
            [self addSubview:bar];
            [self.bars addObject:bar];
        }
        [self applyStaticHeightsAnimated:NO];
    }
    return self;
}

- (void)dealloc {
    [self.animTimer invalidate];
    self.animTimer = nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.animating) [self applyStaticHeightsAnimated:NO];
}

- (void)applyHeights:(const CGFloat *)fracs animated:(BOOL)animated {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat barW = 2.0f;
    CGFloat gap = 2.0f;
    CGFloat totalW = 6.0f * barW + 5.0f * gap;
    CGFloat startX = floorf((float)((w - totalW) * 0.5f));

    void (^apply)(void) = ^{
        for (NSUInteger i = 0; i < self.bars.count && i < 6; i++) {
            UIView *bar = [self.bars objectAtIndex:i];
            CGFloat bh = MAX(3.0f, floorf((float)(h * fracs[i])));
            CGFloat by = floorf((float)((h - bh) * 0.5f));
            bar.frame = CGRectMake(startX + (CGFloat)i * (barW + gap), by, barW, bh);
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.18
                              delay:0.0
                            options:(UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState)
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

- (void)applyStaticHeightsAnimated:(BOOL)animated {
    static const CGFloat rest[6] = { 0.26f, 0.48f, 0.72f, 0.54f, 0.36f, 0.24f };
    [self applyHeights:rest animated:animated];
}

- (void)onTick {
    self.tick = self.tick + 1;
    static const CGFloat envelope[6] = { 0.55f, 0.85f, 1.00f, 0.92f, 0.78f, 0.50f };
    CGFloat h[6];
    for (int i = 0; i < 6; i++) {
        double phase = (double)self.tick * (0.95 + (double)i * 0.37) + (double)i * 1.4;
        CGFloat wave = 0.30f + 0.70f * (CGFloat)(0.5 + 0.5 * sin(phase));
        h[i] = MAX(0.22f, MIN(1.0f, wave * envelope[i]));
    }
    [self applyHeights:h animated:YES];
}

- (void)setAnimating:(BOOL)animating {
    if (_animating == animating) return;
    _animating = animating;
    if (animating) {
        [self.animTimer invalidate];
        self.animTimer = [NSTimer scheduledTimerWithTimeInterval:0.20
                                                          target:self
                                                        selector:@selector(onTick)
                                                        userInfo:nil
                                                         repeats:YES];
        [self onTick];
    } else {
        [self.animTimer invalidate];
        self.animTimer = nil;
        [self applyStaticHeightsAnimated:YES];
    }
}

@end

// ============================================================================
// Modern Frosted Glass Lock Screen Now Playing Card View
// ============================================================================
@class LMC18NowPlayingCardView;

@protocol LMC18NowPlayingCardDelegate <NSObject>
- (void)cardDidTapArtwork:(LMC18NowPlayingCardView *)card;
- (void)cardDidTapPrev:(LMC18NowPlayingCardView *)card;
- (void)cardDidTapPlayPause:(LMC18NowPlayingCardView *)card;
- (void)cardDidTapNext:(LMC18NowPlayingCardView *)card;
- (void)cardDidTapShuffle:(LMC18NowPlayingCardView *)card;
- (void)card:(LMC18NowPlayingCardView *)card didSeekToFraction:(float)fraction;
- (void)card:(LMC18NowPlayingCardView *)card didChangeVolume:(float)volume;
- (float)cardCurrentSystemVolume:(LMC18NowPlayingCardView *)card;
@end

@interface LMC18NowPlayingCardView : UIView
@property (nonatomic, weak) id<LMC18NowPlayingCardDelegate> delegate;
@property (nonatomic, strong) UIView *glassView;
@property (nonatomic, strong) UIImageView *backdropImageView;
@property (nonatomic, strong) UIView *artTintView;
@property (nonatomic, strong) UIView *darkVeilView;
@property (nonatomic, strong) UIButton *artworkButton;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) LMC18WaveformView *waveformView;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *remainingLabel;
@property (nonatomic, strong) LMC18PillSlider *scrubber;
@property (nonatomic, strong) UIView *transportContainer;
@property (nonatomic, strong) UIButton *volumeButton;
@property (nonatomic, strong) UIButton *prevButton;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, strong) UIButton *shuffleButton;
@property (nonatomic, strong) UIView *volumeContainer;
@property (nonatomic, strong) UIButton *volDoneButton;
@property (nonatomic, strong) UIButton *volLowButton;
@property (nonatomic, strong) UIButton *volHighButton;
@property (nonatomic, strong) LMC18PillSlider *volumeSlider;
@property (nonatomic, strong) NSTimer *volumeAutoHideTimer;
@property (nonatomic, assign) BOOL showingVolumeBar;
@property (nonatomic, assign) BOOL shuffleEnabled;
@property (nonatomic, assign) BOOL expandedMode;
@property (nonatomic, assign) double trackDuration;
@property (nonatomic, assign) BOOL isPlaying;
- (void)updateBackdropImage:(UIImage *)blurredWallpaper screenBounds:(CGRect)screenBounds;
- (void)updateTitle:(NSString *)title artist:(NSString *)artist artwork:(UIImage *)artwork;
- (void)updateIsPlaying:(BOOL)playing waveformAllowed:(BOOL)waveformAllowed;
- (void)updateElapsed:(double)elapsed duration:(double)duration;
- (void)updateVolumeSlider:(float)volume animated:(BOOL)animated;
- (void)updateShuffleEnabled:(BOOL)enabled;
- (void)setExpandedMode:(BOOL)expanded animated:(BOOL)animated;
- (void)hideVolumeBarAnimated:(BOOL)animated;
@end

@implementation LMC18NowPlayingCardView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = NO;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.28f;
        self.layer.shadowRadius = 12.0f;
        self.layer.shadowOffset = CGSizeMake(0.0f, 5.0f);

        self.glassView = [[UIView alloc] initWithFrame:self.bounds];
        self.glassView.backgroundColor = [UIColor colorWithRed:0.10f green:0.10f blue:0.13f alpha:0.62f];
        self.glassView.clipsToBounds = YES;
        self.glassView.layer.cornerRadius = 18.0f;
        self.glassView.layer.borderWidth = 0.5f;
        self.glassView.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
        [self addSubview:self.glassView];

        self.backdropImageView = [[UIImageView alloc] initWithFrame:self.bounds];
        self.backdropImageView.contentMode = UIViewContentModeScaleAspectFill;
        self.backdropImageView.userInteractionEnabled = NO;
        [self.glassView addSubview:self.backdropImageView];

        self.artTintView = [[UIView alloc] initWithFrame:self.bounds];
        self.artTintView.backgroundColor = [UIColor clearColor];
        self.artTintView.alpha = 0.16f;
        self.artTintView.userInteractionEnabled = NO;
        [self.glassView addSubview:self.artTintView];

        self.darkVeilView = [[UIView alloc] initWithFrame:self.bounds];
        self.darkVeilView.backgroundColor = [UIColor colorWithRed:0.06f green:0.06f blue:0.08f alpha:0.48f];
        self.darkVeilView.userInteractionEnabled = NO;
        [self.glassView addSubview:self.darkVeilView];

        self.artworkButton = [UIButton buttonWithType:UIButtonTypeCustom];
        self.artworkButton.clipsToBounds = YES;
        self.artworkButton.layer.cornerRadius = 8.0f;
        self.artworkButton.layer.borderWidth = 0.5f;
        self.artworkButton.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.18f].CGColor;
        self.artworkButton.imageView.contentMode = UIViewContentModeScaleAspectFill;
        [self.artworkButton setImage:LMC18PlaceholderArtworkImage() forState:UIControlStateNormal];
        [self.artworkButton addTarget:self action:@selector(onButtonDown:) forControlEvents:UIControlEventTouchDown];
        [self.artworkButton addTarget:self action:@selector(onButtonUp:) forControlEvents:(UIControlEventTouchUpOutside | UIControlEventTouchCancel)];
        [self.artworkButton addTarget:self action:@selector(onArtworkTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.glassView addSubview:self.artworkButton];

        self.titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        self.titleLabel.backgroundColor = [UIColor clearColor];
        self.titleLabel.textColor = [UIColor whiteColor];
        self.titleLabel.font = [UIFont fontWithName:@"HelveticaNeue-Bold" size:13.5f];
        if (!self.titleLabel.font) self.titleLabel.font = [UIFont boldSystemFontOfSize:13.5f];
        self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        self.titleLabel.text = @"Not Playing";
        [self.glassView addSubview:self.titleLabel];

        self.artistLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        self.artistLabel.backgroundColor = [UIColor clearColor];
        self.artistLabel.textColor = [UIColor colorWithWhite:1.0f alpha:0.68f];
        self.artistLabel.font = [UIFont fontWithName:@"HelveticaNeue" size:12.0f];
        if (!self.artistLabel.font) self.artistLabel.font = [UIFont systemFontOfSize:12.0f];
        self.artistLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        self.artistLabel.text = @"";
        [self.glassView addSubview:self.artistLabel];

        self.waveformView = [[LMC18WaveformView alloc] initWithFrame:CGRectZero];
        [self.glassView addSubview:self.waveformView];

        UIFont *timeFont = [UIFont fontWithName:@"HelveticaNeue-Medium" size:10.0f];
        if (!timeFont) timeFont = [UIFont boldSystemFontOfSize:10.0f];

        self.elapsedLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        self.elapsedLabel.backgroundColor = [UIColor clearColor];
        self.elapsedLabel.textColor = [UIColor colorWithWhite:1.0f alpha:0.62f];
        self.elapsedLabel.font = timeFont;
        self.elapsedLabel.textAlignment = NSTextAlignmentLeft;
        self.elapsedLabel.text = @"0:00";
        [self.glassView addSubview:self.elapsedLabel];

        self.remainingLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        self.remainingLabel.backgroundColor = [UIColor clearColor];
        self.remainingLabel.textColor = [UIColor colorWithWhite:1.0f alpha:0.62f];
        self.remainingLabel.font = timeFont;
        self.remainingLabel.textAlignment = NSTextAlignmentRight;
        self.remainingLabel.text = @"-0:00";
        [self.glassView addSubview:self.remainingLabel];

        __weak LMC18NowPlayingCardView *weakSelf = self;

        self.scrubber = [[LMC18PillSlider alloc] initWithFrame:CGRectZero];
        [self.scrubber addTarget:self action:@selector(onScrubberChanged:) forControlEvents:UIControlEventValueChanged];
        self.scrubber.onValueCommitted = ^(float val) {
            LMC18NowPlayingCardView *ss = weakSelf;
            if (ss && ss.delegate) {
                [ss.delegate card:ss didSeekToFraction:val];
            }
        };
        [self.glassView addSubview:self.scrubber];

        self.transportContainer = [[UIView alloc] initWithFrame:CGRectZero];
        self.transportContainer.backgroundColor = [UIColor clearColor];
        [self.glassView addSubview:self.transportContainer];

        self.volumeButton = [self makeControlButtonWithImage:LMC18SpeakerIconImage(YES) alpha:0.78f action:@selector(onVolumeButtonTapped:)];
        [self.transportContainer addSubview:self.volumeButton];

        self.prevButton = [self makeControlButtonWithImage:LMC18PrevIconImage() alpha:0.78f action:@selector(onPrevTapped:)];
        [self.transportContainer addSubview:self.prevButton];

        self.playPauseButton = [self makeControlButtonWithImage:LMC18PlayIconImage() alpha:1.0f action:@selector(onPlayPauseTapped:)];
        [self.transportContainer addSubview:self.playPauseButton];

        self.nextButton = [self makeControlButtonWithImage:LMC18NextIconImage() alpha:0.95f action:@selector(onNextTapped:)];
        [self.transportContainer addSubview:self.nextButton];

        self.shuffleButton = [self makeControlButtonWithImage:LMC18ShuffleIconImage() alpha:0.55f action:@selector(onShuffleTapped:)];
        self.shuffleButton.backgroundColor = [UIColor clearColor];
        self.shuffleButton.layer.cornerRadius = 14.0f;
        [self.transportContainer addSubview:self.shuffleButton];

        self.volumeContainer = [[UIView alloc] initWithFrame:CGRectZero];
        self.volumeContainer.backgroundColor = [UIColor clearColor];
        self.volumeContainer.alpha = 0.0f;
        self.volumeContainer.hidden = YES;
        [self.glassView addSubview:self.volumeContainer];

        self.volDoneButton = [self makeControlButtonWithImage:LMC18SpeakerIconImage(YES) alpha:1.0f action:@selector(onVolumeButtonTapped:)];
        self.volDoneButton.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.16f];
        self.volDoneButton.layer.cornerRadius = 14.0f;
        [self.volumeContainer addSubview:self.volDoneButton];

        self.volLowButton = [self makeControlButtonWithImage:LMC18SpeakerIconImage(NO) alpha:0.68f action:@selector(onVolumeStepDown:)];
        [self.volumeContainer addSubview:self.volLowButton];

        self.volHighButton = [self makeControlButtonWithImage:LMC18SpeakerIconImage(YES) alpha:0.90f action:@selector(onVolumeStepUp:)];
        [self.volumeContainer addSubview:self.volHighButton];

        self.volumeSlider = [[LMC18PillSlider alloc] initWithFrame:CGRectZero];
        [self.volumeSlider addTarget:self action:@selector(onVolumeSliderChanged:) forControlEvents:UIControlEventValueChanged];
        self.volumeSlider.onValueCommitted = ^(float val) {
            LMC18NowPlayingCardView *ss = weakSelf;
            if (ss) {
                [ss scheduleVolumeAutoHide];
                if (ss.delegate) [ss.delegate card:ss didChangeVolume:val];
            }
        };
        [self.volumeContainer addSubview:self.volumeSlider];
    }
    return self;
}

- (void)dealloc {
    [self.volumeAutoHideTimer invalidate];
    self.volumeAutoHideTimer = nil;
}

- (UIButton *)makeControlButtonWithImage:(UIImage *)image alpha:(CGFloat)alpha action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.backgroundColor = [UIColor clearColor];
    btn.alpha = alpha;
    btn.showsTouchWhenHighlighted = NO;
    btn.adjustsImageWhenHighlighted = NO;
    [btn setImage:image forState:UIControlStateNormal];
    [btn addTarget:self action:@selector(onButtonDown:) forControlEvents:UIControlEventTouchDown];
    [btn addTarget:self action:@selector(onButtonUp:) forControlEvents:(UIControlEventTouchUpOutside | UIControlEventTouchCancel)];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;

    self.glassView.frame = self.bounds;
    self.artTintView.frame = self.bounds;
    self.darkVeilView.frame = self.bounds;
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:18.0f].CGPath;

    CGFloat waveW = 22.0f;
    self.waveformView.frame = CGRectMake(w - 12.0f - waveW, self.expandedMode ? 19.0f : 21.0f, waveW, 16.0f);

    if (CGAffineTransformIsIdentity(self.artworkButton.transform)) {
        self.artworkButton.frame = CGRectMake(12.0f, 10.0f, 38.0f, 38.0f);
    }

    if (self.expandedMode) {
        CGFloat sidePad = 38.0f;
        CGFloat textW = MAX(60.0f, w - sidePad * 2.0f);
        self.titleLabel.textAlignment = NSTextAlignmentCenter;
        self.artistLabel.textAlignment = NSTextAlignmentCenter;
        self.titleLabel.frame = CGRectMake(sidePad, 11.0f, textW, 18.0f);
        self.artistLabel.frame = CGRectMake(sidePad, 29.0f, textW, 16.0f);
    } else {
        CGFloat textX = 58.0f;
        CGFloat textW = MAX(40.0f, (w - 12.0f - waveW - 6.0f) - textX);
        self.titleLabel.textAlignment = NSTextAlignmentLeft;
        self.artistLabel.textAlignment = NSTextAlignmentLeft;
        self.titleLabel.frame = CGRectMake(textX, 11.0f, textW, 18.0f);
        self.artistLabel.frame = CGRectMake(textX, 29.0f, textW, 16.0f);
    }

    CGFloat scrubY = 52.0f;
    self.elapsedLabel.frame = CGRectMake(12.0f, scrubY + 5.0f, 34.0f, 12.0f);
    self.remainingLabel.frame = CGRectMake(w - 12.0f - 36.0f, scrubY + 5.0f, 36.0f, 12.0f);
    self.scrubber.frame = CGRectMake(50.0f, scrubY, MAX(60.0f, w - 102.0f), 22.0f);

    CGFloat ctrlY = 75.0f;
    CGFloat ctrlH = MAX(32.0f, h - ctrlY - 3.0f);
    self.transportContainer.frame = CGRectMake(0.0f, ctrlY, w, ctrlH);
    self.volumeContainer.frame = CGRectMake(0.0f, ctrlY, w, ctrlH);

    CGFloat midX = w * 0.5f;
    CGFloat pillSize = MIN(28.0f, ctrlH - 4.0f);
    CGFloat pillY = floorf((float)((ctrlH - pillSize) * 0.5f));
    self.volumeButton.frame    = CGRectMake(8.0f,                 0.0f, 34.0f, ctrlH);
    self.prevButton.frame      = CGRectMake(midX - 52.0f - 21.0f, 0.0f, 42.0f, ctrlH);
    self.playPauseButton.frame = CGRectMake(midX - 21.0f,         0.0f, 42.0f, ctrlH);
    self.nextButton.frame      = CGRectMake(midX + 52.0f - 21.0f, 0.0f, 42.0f, ctrlH);
    self.shuffleButton.frame   = CGRectMake(w - 11.0f - pillSize, pillY, pillSize, pillSize);
    self.shuffleButton.layer.cornerRadius = pillSize * 0.5f;

    self.volDoneButton.frame = CGRectMake(11.0f, pillY, pillSize, pillSize);
    self.volDoneButton.layer.cornerRadius = pillSize * 0.5f;
    self.volLowButton.frame  = CGRectMake(44.0f, 0.0f, 24.0f, ctrlH);
    self.volHighButton.frame = CGRectMake(w - 10.0f - 26.0f, 0.0f, 26.0f, ctrlH);
    CGFloat volSliderX = 70.0f;
    CGFloat volSliderW = MAX(60.0f, (self.volHighButton.frame.origin.x - 4.0f) - volSliderX);
    self.volumeSlider.frame = CGRectMake(volSliderX, (ctrlH - 22.0f) * 0.5f, volSliderW, 22.0f);
}

- (void)setExpandedMode:(BOOL)expanded animated:(BOOL)animated {
    self.expandedMode = expanded;
    self.artworkButton.userInteractionEnabled = !expanded;
    void (^apply)(void) = ^{
        self.artworkButton.alpha = expanded ? 0.0f : 1.0f;
        self.artworkButton.transform = expanded ? CGAffineTransformMakeScale(0.55f, 0.55f) : CGAffineTransformIdentity;
        [self setNeedsLayout];
        [self layoutIfNeeded];
    };
    if (!animated) {
        apply();
        return;
    }
    LMC18SmoothAnimate(expanded ? 0.46 : 0.42, apply, nil);
}

- (void)updateBackdropImage:(UIImage *)blurredWallpaper screenBounds:(CGRect)screenBounds {
    self.backdropImageView.image = blurredWallpaper;
    self.backdropImageView.frame = CGRectMake(-self.frame.origin.x,
                                              -self.frame.origin.y,
                                              screenBounds.size.width,
                                              screenBounds.size.height);
}

- (void)updateTitle:(NSString *)title artist:(NSString *)artist artwork:(UIImage *)artwork {
    self.titleLabel.text = (title.length > 0) ? title : @"Not Playing";
    self.artistLabel.text = (artist.length > 0) ? artist : @"";
    UIImage *finalArt = artwork ? artwork : LMC18PlaceholderArtworkImage();
    [self.artworkButton setImage:finalArt forState:UIControlStateNormal];
    if (artwork) {
        self.artTintView.backgroundColor = LMC18AverageColorFromImage(artwork);
        self.artTintView.alpha = 0.18f;
    } else {
        self.artTintView.backgroundColor = [UIColor clearColor];
        self.artTintView.alpha = 0.0f;
    }
}

- (void)updateIsPlaying:(BOOL)playing waveformAllowed:(BOOL)waveformAllowed {
    self.isPlaying = playing;
    [self.playPauseButton setImage:(playing ? LMC18PauseIconImage() : LMC18PlayIconImage())
                          forState:UIControlStateNormal];
    [self.waveformView setAnimating:(playing && waveformAllowed)];
}

- (void)updateElapsed:(double)elapsed duration:(double)duration {
    if (!isfinite(duration) || duration < 0.0) duration = 0.0;
    if (!isfinite(elapsed) || elapsed < 0.0) elapsed = 0.0;
    if (duration > 0.0 && elapsed > duration) elapsed = duration;
    self.trackDuration = duration;

    if (!self.scrubber.isDragging) {
        float frac = (duration > 0.5) ? (float)(elapsed / duration) : 0.0f;
        [self.scrubber setValue:frac animated:NO];
        self.elapsedLabel.text = LMC18FormatTime(elapsed, NO);
        double rem = (duration > 0.0) ? MAX(0.0, duration - elapsed) : 0.0;
        self.remainingLabel.text = LMC18FormatTime(rem, YES);
    }
}

- (void)onButtonDown:(UIButton *)btn {
    LMC18RestartLockScreenDimTimer();
    [UIView animateWithDuration:0.08 animations:^{
        btn.transform = CGAffineTransformMakeScale(0.86f, 0.86f);
    }];
}

- (void)onButtonUp:(UIButton *)btn {
    LMC18FluidAnimate(0.22, ^{
        btn.transform = CGAffineTransformIdentity;
    }, nil);
}

- (void)onArtworkTapped:(UIButton *)btn {
    [self onButtonUp:btn];
    if (self.delegate) [self.delegate cardDidTapArtwork:self];
}

- (void)onPrevTapped:(UIButton *)btn {
    [self onButtonUp:btn];
    if (self.delegate) [self.delegate cardDidTapPrev:self];
}

- (void)onPlayPauseTapped:(UIButton *)btn {
    [self onButtonUp:btn];
    if (self.delegate) [self.delegate cardDidTapPlayPause:self];
}

- (void)onNextTapped:(UIButton *)btn {
    [self onButtonUp:btn];
    if (self.delegate) [self.delegate cardDidTapNext:self];
}

- (void)updateVolumeSlider:(float)volume animated:(BOOL)animated {
    if (!self.volumeSlider.isDragging) {
        [self.volumeSlider setValue:MAX(0.0f, MIN(1.0f, volume)) animated:animated];
    }
}

- (void)updateShuffleEnabled:(BOOL)enabled {
    self.shuffleEnabled = enabled;
    self.shuffleButton.alpha = enabled ? 1.0f : 0.52f;
    self.shuffleButton.backgroundColor = enabled
        ? [UIColor colorWithWhite:1.0f alpha:0.20f]
        : [UIColor clearColor];
}

- (void)onScrubberChanged:(LMC18PillSlider *)slider {
    if (self.trackDuration > 0.5) {
        double target = (double)slider.value * self.trackDuration;
        self.elapsedLabel.text = LMC18FormatTime(target, NO);
        self.remainingLabel.text = LMC18FormatTime(MAX(0.0, self.trackDuration - target), YES);
    }
}

- (void)scheduleVolumeAutoHide {
    [self.volumeAutoHideTimer invalidate];
    self.volumeAutoHideTimer = [NSTimer scheduledTimerWithTimeInterval:4.0
                                                                target:self
                                                              selector:@selector(onVolumeAutoHideFired)
                                                              userInfo:nil
                                                               repeats:NO];
}

- (void)onVolumeAutoHideFired {
    if (!self.volumeSlider.isDragging) {
        [self hideVolumeBarAnimated:YES];
    } else {
        [self scheduleVolumeAutoHide];
    }
}

- (void)hideVolumeBarAnimated:(BOOL)animated {
    [self.volumeAutoHideTimer invalidate];
    self.volumeAutoHideTimer = nil;
    if (!self.showingVolumeBar) return;
    self.showingVolumeBar = NO;
    self.transportContainer.hidden = NO;
    if (!animated) {
        self.transportContainer.alpha = 1.0f;
        self.volumeContainer.alpha = 0.0f;
        self.volumeContainer.hidden = YES;
        return;
    }
    LMC18FluidAnimate(0.24, ^{
        self.transportContainer.alpha = 1.0f;
        self.volumeContainer.alpha = 0.0f;
    }, ^(BOOL finished) {
        if (!self.showingVolumeBar) self.volumeContainer.hidden = YES;
    });
}

- (void)showVolumeBarAnimated:(BOOL)animated {
    if (self.showingVolumeBar) {
        [self scheduleVolumeAutoHide];
        return;
    }
    self.showingVolumeBar = YES;
    float curVol = self.delegate ? [self.delegate cardCurrentSystemVolume:self] : 0.5f;
    [self.volumeSlider setValue:curVol animated:NO];
    self.volumeContainer.hidden = NO;
    if (!animated) {
        self.transportContainer.alpha = 0.0f;
        self.transportContainer.hidden = YES;
        self.volumeContainer.alpha = 1.0f;
        [self scheduleVolumeAutoHide];
        return;
    }
    self.volumeContainer.alpha = 0.0f;
    LMC18FluidAnimate(0.24, ^{
        self.transportContainer.alpha = 0.0f;
        self.volumeContainer.alpha = 1.0f;
    }, ^(BOOL finished) {
        if (self.showingVolumeBar) self.transportContainer.hidden = YES;
    });
    [self scheduleVolumeAutoHide];
}

- (void)onVolumeButtonTapped:(UIButton *)btn {
    [self onButtonUp:btn];
    if (self.showingVolumeBar) {
        [self hideVolumeBarAnimated:YES];
    } else {
        [self showVolumeBarAnimated:YES];
    }
}

- (void)onVolumeStepDown:(UIButton *)btn {
    [self onButtonUp:btn];
    float cur = self.delegate ? [self.delegate cardCurrentSystemVolume:self] : self.volumeSlider.value;
    float next = MAX(0.0f, cur - 0.10f);
    [self.volumeSlider setValue:next animated:YES];
    [self scheduleVolumeAutoHide];
    if (self.delegate) [self.delegate card:self didChangeVolume:next];
}

- (void)onVolumeStepUp:(UIButton *)btn {
    [self onButtonUp:btn];
    float cur = self.delegate ? [self.delegate cardCurrentSystemVolume:self] : self.volumeSlider.value;
    float next = MIN(1.0f, cur + 0.10f);
    [self.volumeSlider setValue:next animated:YES];
    [self scheduleVolumeAutoHide];
    if (self.delegate) [self.delegate card:self didChangeVolume:next];
}

- (void)onShuffleTapped:(UIButton *)btn {
    [self onButtonUp:btn];
    if (self.delegate) [self.delegate cardDidTapShuffle:self];
}

- (void)onVolumeSliderChanged:(LMC18PillSlider *)slider {
    [self scheduleVolumeAutoHide];
    if (self.delegate) [self.delegate card:self didChangeVolume:slider.value];
}

@end

// ============================================================================
// Pass-through Container View (Touches outside the Music Card pass to stock LS)
// ============================================================================
@interface LMC18PassThroughContainer : UIView
@end

@implementation LMC18PassThroughContainer
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self) ? nil : v;
}
@end

// ============================================================================
// Standalone Lock Screen Music Card Coordinator (Singleton in SpringBoard)
// ============================================================================
@interface LMC18MusicCardController : NSObject <LMC18NowPlayingCardDelegate>
@property (nonatomic, weak) SBAwayView *awayView;
@property (nonatomic, strong) LMC18PassThroughContainer *cardContainer;
@property (nonatomic, strong) LMC18NowPlayingCardView *cardView;
// Expanded Album Art overlay
@property (nonatomic, strong) UIView *expandedOverlay;
@property (nonatomic, strong) UIImageView *expandedBackdropView;
@property (nonatomic, strong) UIView *expandedDimView;
@property (nonatomic, strong) UIView *expandedArtShadow;
@property (nonatomic, strong) UIImageView *expandedArtView;
// State
@property (nonatomic, assign) BOOL isExpanded;
@property (nonatomic, assign) BOOL isScreenAwake;
@property (nonatomic, assign) BOOL isAdjustingLayout;
@property (nonatomic, assign) BOOL passcodeActive;
@property (nonatomic, assign) BOOL cardVisible;
@property (nonatomic, assign) BOOL forceShowCard;
@property (nonatomic, assign) BOOL notificationsActive;
@property (nonatomic, assign) CFAbsoluteTime unlockSuppressUntil;
@property (nonatomic, assign) CFAbsoluteTime trackChangeGraceUntil;
@property (nonatomic, strong) NSTimer *progressTimer;
@property (nonatomic, strong) NSTimer *pendingHideTimer;
@property (nonatomic, strong) UIImage *cachedWallpaperBlur;
@property (nonatomic, copy) NSString *lastTrackKey;
@property (nonatomic, copy) NSString *currentTrackTitle;
@property (nonatomic, strong) UIImage *cachedArtwork;
@property (nonatomic, strong) UIImage *cachedArtBlur;
@property (nonatomic, assign) BOOL observersRegistered;
@property (nonatomic, assign) BOOL shuffleActive;
// Smooth elapsed time anchor & seek stability
@property (nonatomic, copy) NSString *anchorTrackKey;
@property (nonatomic, assign) BOOL hasTimeAnchor;
@property (nonatomic, assign) double lastAnchorElapsed;
@property (nonatomic, assign) CFAbsoluteTime lastAnchorMonoTime;
@property (nonatomic, assign) double lastReportedRawElapsed;
@property (nonatomic, assign) BOOL lastKnownPlaying;
@property (nonatomic, assign) double lastKnownRate;
@property (nonatomic, assign) CFAbsoluteTime seekLockUntil;
@property (nonatomic, assign) double seekLockTarget;
@property (nonatomic, assign) CFAbsoluteTime seekLockStartTime;
@property (nonatomic, assign) double lastSeekSentTarget;
@property (nonatomic, assign) CFAbsoluteTime lastSeekSentTime;
+ (LMC18MusicCardController *)sharedController;
- (BOOL)isUnlockSuppressed;
- (BOOL)isPasscodeView:(UIView *)view;
- (BOOL)shouldSuppressAwayDateTitle:(NSString *)title;
- (void)syncAwayDateTitleVisibilityInDateView:(UIView *)dateView;
- (void)attachToAwayView:(SBAwayView *)awayView;
- (void)layoutForAwayView:(SBAwayView *)awayView;
- (void)hideStockNowPlayingArtInAwayView:(SBAwayView *)awayView;
- (void)handleScreenWake;
- (void)handleScreenDim;
- (void)handleUnlockStarting;
- (void)handleUnlockCancelled;
- (void)handleUnlocked;
- (void)handleDoubleTapHomeOnLockScreen;
- (void)refreshNowPlayingAnimated:(BOOL)animated;
@end

@implementation LMC18MusicCardController

+ (LMC18MusicCardController *)sharedController {
    static LMC18MusicCardController *shared = nil;
    if (!shared) {
        shared = [[LMC18MusicCardController alloc] init];
    }
    return shared;
}

- (id)init {
    self = [super init];
    if (self) {
        self.isScreenAwake = YES;
        [self registerObserversIfNeeded];
    }
    return self;
}

- (void)registerObserversIfNeeded {
    if (self.observersRegistered) return;
    self.observersRegistered = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(onMediaNotification:) name:@"SBMediaNowPlayingChangedNotification" object:nil];
    [nc addObserver:self selector:@selector(onMediaNotification:) name:@"SBMediaNowPlayingAppChangedNotification" object:nil];
    [nc addObserver:self selector:@selector(onMediaNotification:) name:@"SBMediaNowPlayingPlaybackStateChangedNotification" object:nil];
    [nc addObserver:self selector:@selector(onMediaNotification:) name:MPMusicPlayerControllerNowPlayingItemDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(onMediaNotification:) name:MPMusicPlayerControllerPlaybackStateDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(onWallpaperChanged:) name:@"SBWallpaperDidChangeNotification" object:nil];
    [nc addObserver:self selector:@selector(onWallpaperChanged:) name:@"SBWallpaperImageChangedNotification" object:nil];
    [nc addObserver:self selector:@selector(onSystemVolumeChanged:) name:@"AVSystemController_SystemVolumeDidChangeNotification" object:nil];

    @try {
        [[MPMusicPlayerController iPodMusicPlayer] beginGeneratingPlaybackNotifications];
    } @catch (NSException *e) {
    }
}

- (void)onMediaNotification:(NSNotification *)note {
    [self refreshNowPlayingAnimated:YES];
}

- (void)onSystemVolumeChanged:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self onSystemVolumeChanged:note];
        });
        return;
    }
    if (!self.cardView || !self.cardView.showingVolumeBar || self.cardView.volumeSlider.isDragging) return;
    float vol = [self cardCurrentSystemVolume:self.cardView];
    [self.cardView updateVolumeSlider:vol animated:YES];
}

- (void)onWallpaperChanged:(NSNotification *)note {
    self.cachedWallpaperBlur = nil;
    if (self.awayView && self.cardVisible && !self.isExpanded) {
        [self captureWallpaperBackdropIfNeeded:YES];
    }
}

- (BOOL)resolveScreenAwake {
    Class acCls = NSClassFromString(@"SBAwayController");
    if (acCls && [acCls respondsToSelector:@selector(sharedAwayControllerIfExists)]) {
        SBAwayController *ac = [acCls sharedAwayControllerIfExists];
        if (ac && [ac respondsToSelector:@selector(isDimmed)]) {
            if (![ac isDimmed] && self.awayView && self.awayView.window) {
                self.isScreenAwake = YES;
            }
        }
    }
    return self.isScreenAwake;
}

- (BOOL)isUnlockSuppressed {
    return (CFAbsoluteTimeGetCurrent() < self.unlockSuppressUntil);
}

#pragma mark - Stock View Helpers

- (BOOL)isPasscodeView:(UIView *)view {
    if (!view) return NO;
    NSString *cls = NSStringFromClass([view class]);
    if (!cls || [cls hasPrefix:@"LMC18"]) return NO;
    return ([cls rangeOfString:@"DeviceLockView" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [cls rangeOfString:@"PasscodeLockView" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [cls rangeOfString:@"PasscodeView" options:NSCaseInsensitiveSearch].location != NSNotFound);
}

- (NSString *)activeNowPlayingTitleForMatching {
    if (self.currentTrackTitle.length > 0) return self.currentTrackTitle;
    SBMediaController *mc = [self mediaController];
    if (mc && [mc respondsToSelector:@selector(nowPlayingTitle)]) {
        NSString *t = [mc nowPlayingTitle];
        if ([t isKindOfClass:[NSString class]] && t.length > 0) return t;
    }
    NSDictionary *info = [self nowPlayingInfoFromMediaController:mc];
    if (info) {
        id t = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoTitle"];
        if ([t isKindOfClass:[NSString class]] && [(NSString *)t length] > 0) return (NSString *)t;
    }
    return nil;
}

- (BOOL)shouldSuppressAwayDateTitle:(NSString *)title {
    if (title.length == 0) return NO;
    // Never hide battery charging percentage strings
    if ([title rangeOfString:@"%"].location != NSNotFound) return NO;
    NSString *trackTitle = [self activeNowPlayingTitleForMatching];
    if (trackTitle.length > 0) {
        if ([title isEqualToString:trackTitle]) return YES;
        if ([title rangeOfString:trackTitle options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    if (self.cardVisible) {
        SBMediaController *mc = [self mediaController];
        BOOL hasTrack = (mc && [mc respondsToSelector:@selector(hasTrack)]) ? [mc hasTrack] : NO;
        BOOL playing = (mc && [mc respondsToSelector:@selector(isPlaying)]) ? [mc isPlaying] : NO;
        if (hasTrack || playing) return YES;
    }
    return NO;
}

- (void)hideMatchingSongLabelsInView:(UIView *)root trackTitle:(NSString *)trackTitle shouldHide:(BOOL)shouldHide depth:(int)depth {
    if (!root || depth > 3) return;
    if (root == self.cardContainer || root == self.expandedOverlay) return;
    for (UIView *sub in root.subviews) {
        if (sub == self.cardContainer || sub == self.expandedOverlay) continue;
        if ([sub isKindOfClass:[UILabel class]]) {
            UILabel *lbl = (UILabel *)sub;
            NSString *txt = lbl.text;
            BOOL matchesTrack = (trackTitle.length > 0 && txt.length > 0 &&
                                 [txt rangeOfString:@"%"].location == NSNotFound &&
                                 ([txt isEqualToString:trackTitle] ||
                                  [txt rangeOfString:trackTitle options:NSCaseInsensitiveSearch].location != NSNotFound));
            if (shouldHide && matchesTrack) {
                lbl.hidden = YES;
                lbl.alpha = 0.0f;
            } else if (!shouldHide && lbl.hidden && lbl.alpha == 0.0f && txt.length > 0 &&
                       [txt rangeOfString:@"%"].location != NSNotFound) {
                lbl.hidden = NO;
                lbl.alpha = 1.0f;
            }
        } else if (sub.subviews.count > 0) {
            [self hideMatchingSongLabelsInView:sub trackTitle:trackTitle shouldHide:shouldHide depth:(depth + 1)];
        }
    }
}

- (void)syncAwayDateTitleVisibilityInDateView:(UIView *)dateView {
    NSString *trackTitle = [self activeNowPlayingTitleForMatching];
    BOOL shouldHide = (self.cardVisible || trackTitle.length > 0);

    if (dateView) {
        @try {
            id titleLblObj = [dateView valueForKey:@"_titleLabel"];
            if ([titleLblObj isKindOfClass:[UIView class]]) {
                UIView *titleLbl = (UIView *)titleLblObj;
                NSString *txt = [titleLbl isKindOfClass:[UILabel class]] ? [(UILabel *)titleLbl text] : nil;
                BOOL isBatteryText = (txt.length > 0 && [txt rangeOfString:@"%"].location != NSNotFound);
                if (shouldHide && !isBatteryText) {
                    titleLbl.hidden = YES;
                    titleLbl.alpha = 0.0f;
                } else if (!shouldHide) {
                    titleLbl.hidden = NO;
                    titleLbl.alpha = 1.0f;
                }
            }
        } @catch (NSException *e) {
        }

        [self hideMatchingSongLabelsInView:dateView trackTitle:trackTitle shouldHide:shouldHide depth:0];
    }

    // Also hide duplicate track title labels added by Lock Screen weather tweaks (e.g. Forecast) in awayView header
    if (self.awayView && trackTitle.length > 0) {
        for (UIView *sub in self.awayView.subviews) {
            if (sub == self.cardContainer || sub == self.expandedOverlay || sub == dateView) continue;
            if (sub.frame.origin.y < 180.0f) {
                [self hideMatchingSongLabelsInView:sub trackTitle:trackTitle shouldHide:shouldHide depth:0];
            }
        }
    }
}

- (void)hideStockNowPlayingArtInAwayView:(SBAwayView *)awayView {
    if (!awayView) return;
    NSArray *keys = [NSArray arrayWithObjects:@"_nowPlayingArtView", @"_albumArtView", @"_chargingView", nil];
    for (NSString *k in keys) {
        @try {
            id obj = [awayView valueForKey:k];
            if ([obj isKindOfClass:[UIView class]]) {
                UIView *v = (UIView *)obj;
                v.alpha = 0.0f;
                v.hidden = YES;
                v.userInteractionEnabled = NO;
                if ([k isEqualToString:@"_chargingView"]) {
                    v.backgroundColor = [UIColor clearColor];
                }
            }
        } @catch (NSException *e) {
        }
    }

    BOOL foundVisiblePasscode = NO;
    for (UIView *sub in awayView.subviews) {
        if (sub == self.cardContainer || sub == self.expandedOverlay) continue;
        if ([self isPasscodeView:sub]) {
            if (!sub.hidden && sub.alpha > 0.05f) foundVisiblePasscode = YES;
        } else {
            NSString *cls = NSStringFromClass([sub class]);
            if (cls && ([cls rangeOfString:@"NowPlayingArt" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                        [cls rangeOfString:@"AlbumArt" options:NSCaseInsensitiveSearch].location != NSNotFound)) {
                sub.hidden = YES;
                sub.alpha = 0.0f;
                sub.userInteractionEnabled = NO;
            } else if (LMC18IsChargingView(sub)) {
                sub.hidden = YES;
                sub.alpha = 0.0f;
                sub.backgroundColor = [UIColor clearColor];
                sub.userInteractionEnabled = NO;
            }
        }
    }
    if (foundVisiblePasscode != self.passcodeActive) {
        self.passcodeActive = foundVisiblePasscode;
        [self updateOwnViewsVisibility];
    }
}

- (void)updateOwnViewsVisibility {
    BOOL hideAll = (self.passcodeActive || [self isUnlockSuppressed]);
    self.cardContainer.hidden = (hideAll || !self.cardVisible);
    self.cardView.hidden = (hideAll || !self.cardVisible);
    self.expandedOverlay.hidden = (hideAll || !self.isExpanded);
}

- (UIView *)stockBulletinViewInAwayView:(SBAwayView *)awayView {
    if (!awayView) return nil;
    @try {
        if ([awayView respondsToSelector:@selector(bulletinView)]) {
            id bv = [awayView bulletinView];
            if ([bv isKindOfClass:[UIView class]]) return (UIView *)bv;
        }
    } @catch (NSException *e) {
    }
    @try {
        id bv = [awayView valueForKey:@"_bulletinView"];
        if ([bv isKindOfClass:[UIView class]]) return (UIView *)bv;
    } @catch (NSException *e) {
    }
    for (UIView *sub in awayView.subviews) {
        NSString *cls = NSStringFromClass([sub class]);
        if (cls && [cls rangeOfString:@"BulletinList" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return sub;
        }
    }
    return nil;
}

- (UITableView *)findTableViewInView:(UIView *)root depth:(int)depth {
    if (!root || depth > 3) return nil;
    if ([root isKindOfClass:[UITableView class]]) return (UITableView *)root;
    for (UIView *sub in root.subviews) {
        UITableView *found = [self findTableViewInView:sub depth:(depth + 1)];
        if (found) return found;
    }
    return nil;
}

- (BOOL)hasVisibleStockNotificationsInAwayView:(SBAwayView *)awayView {
    UIView *bv = [self stockBulletinViewInAwayView:awayView];
    if (!bv || bv.hidden || bv.alpha <= 0.05f) return NO;
    UITableView *tv = [self findTableViewInView:bv depth:0];
    if (tv) {
        NSInteger sections = [tv numberOfSections];
        NSInteger totalRows = 0;
        for (NSInteger s = 0; s < sections; s++) {
            totalRows += [tv numberOfRowsInSection:s];
        }
        return (totalRows > 0);
    }
    return (bv.frame.size.height > 20.0f && bv.subviews.count > 0);
}

- (UIView *)stockDateViewInAwayView:(SBAwayView *)awayView {
    if (!awayView) return nil;
    NSArray *keys = [NSArray arrayWithObjects:@"_awayDateView", @"_dateView", nil];
    for (NSString *k in keys) {
        @try {
            id obj = [awayView valueForKey:k];
            if ([obj isKindOfClass:[UIView class]]) return (UIView *)obj;
        } @catch (NSException *e) {
        }
    }
    for (UIView *sub in awayView.subviews) {
        NSString *cls = NSStringFromClass([sub class]);
        if (cls && [cls rangeOfString:@"AwayDateView" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return sub;
        }
    }
    return nil;
}

- (UIView *)stockLockBarInAwayView:(SBAwayView *)awayView {
    if (!awayView) return nil;
    @try {
        if ([awayView respondsToSelector:@selector(lockBar)]) {
            UIView *lb = [awayView lockBar];
            if ([lb isKindOfClass:[UIView class]]) return lb;
        }
    } @catch (NSException *e) {
    }
    for (UIView *sub in awayView.subviews) {
        NSString *cls = NSStringFromClass([sub class]);
        if (cls && [cls rangeOfString:@"LockBar" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return sub;
        }
    }
    return nil;
}

- (CGFloat)stockDateBottomYForAwayView:(SBAwayView *)awayView {
    UIView *dv = [self stockDateViewInAwayView:awayView];
    if (dv && !dv.hidden && dv.frame.size.height > 20.0f) {
        CGFloat maxY = CGRectGetMaxY(dv.frame);
        if (maxY >= 80.0f && maxY <= 180.0f) return maxY;
    }
    return 115.0f;
}

- (CGFloat)stockLockBarTopYForAwayView:(SBAwayView *)awayView bounds:(CGRect)bounds {
    CGFloat h = bounds.size.height;
    UIView *lb = [self stockLockBarInAwayView:awayView];
    if (lb && !lb.hidden && lb.frame.size.height > 20.0f) {
        CGFloat topY = lb.frame.origin.y;
        if (topY >= h * 0.55f && topY <= h - 40.0f) return topY;
    }
    return h - 96.0f;
}

#pragma mark - View Creation, Layout & Z-Order

- (void)ensureViewsInAwayView:(SBAwayView *)awayView {
    if (!awayView) return;
    if (self.awayView != awayView) {
        [self.cardContainer removeFromSuperview];
        [self.expandedOverlay removeFromSuperview];
        self.awayView = awayView;
        self.isExpanded = NO;
        self.cachedWallpaperBlur = nil;
    }

    CGRect sb = awayView.bounds;
    if (sb.size.width < 100.0f) sb = [UIScreen mainScreen].bounds;

    if (!self.expandedOverlay) {
        self.expandedOverlay = [[UIView alloc] initWithFrame:sb];
        self.expandedOverlay.backgroundColor = [UIColor clearColor];
        self.expandedOverlay.alpha = 0.0f;
        self.expandedOverlay.hidden = YES;

        self.expandedBackdropView = [[UIImageView alloc] initWithFrame:sb];
        self.expandedBackdropView.contentMode = UIViewContentModeScaleAspectFill;
        self.expandedBackdropView.userInteractionEnabled = NO;
        [self.expandedOverlay addSubview:self.expandedBackdropView];

        self.expandedDimView = [[UIView alloc] initWithFrame:sb];
        self.expandedDimView.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.32f];
        self.expandedDimView.userInteractionEnabled = NO;
        [self.expandedOverlay addSubview:self.expandedDimView];

        self.expandedArtShadow = [[UIView alloc] initWithFrame:CGRectZero];
        self.expandedArtShadow.backgroundColor = [UIColor clearColor];
        self.expandedArtShadow.layer.shadowColor = [UIColor blackColor].CGColor;
        self.expandedArtShadow.layer.shadowOpacity = 0.42f;
        self.expandedArtShadow.layer.shadowRadius = 16.0f;
        self.expandedArtShadow.layer.shadowOffset = CGSizeMake(0.0f, 8.0f);
        [self.expandedOverlay addSubview:self.expandedArtShadow];

        self.expandedArtView = [[UIImageView alloc] initWithFrame:CGRectZero];
        self.expandedArtView.contentMode = UIViewContentModeScaleAspectFill;
        self.expandedArtView.clipsToBounds = YES;
        self.expandedArtView.layer.cornerRadius = 16.0f;
        self.expandedArtView.layer.borderWidth = 0.5f;
        self.expandedArtView.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
        [self.expandedArtShadow addSubview:self.expandedArtView];

        UITapGestureRecognizer *collapseTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onExpandedOverlayTapped)];
        [self.expandedOverlay addGestureRecognizer:collapseTap];
    }

    if (!self.cardContainer) {
        self.cardContainer = [[LMC18PassThroughContainer alloc] initWithFrame:sb];
        self.cardContainer.backgroundColor = [UIColor clearColor];
        self.cardContainer.hidden = YES;

        self.cardView = [[LMC18NowPlayingCardView alloc] initWithFrame:CGRectMake(12.0f, 262.0f, sb.size.width - 24.0f, 114.0f)];
        self.cardView.delegate = self;
        self.cardView.alpha = 0.0f;
        self.cardView.hidden = YES;
        [self.cardContainer addSubview:self.cardView];
    }

    if (self.expandedOverlay.superview != awayView) [awayView addSubview:self.expandedOverlay];
    if (self.cardContainer.superview != awayView) [awayView addSubview:self.cardContainer];
}

- (CGRect)targetCardFrameForAwayView:(SBAwayView *)awayView bounds:(CGRect)bounds hasNotifs:(BOOL)hasNotifs expanded:(BOOL)expanded {
    (void)hasNotifs;
    (void)expanded;
    CGFloat w = bounds.size.width;
    CGFloat lockBarTop = [self stockLockBarTopYForAwayView:awayView bounds:bounds];
    CGFloat cardH = 114.0f;
    CGFloat cardW = w - 24.0f;
    CGFloat cardX = 12.0f;
    CGFloat cardY = floorf((float)(lockBarTop - 8.0f - cardH));
    return CGRectMake(cardX, cardY, cardW, cardH);
}

- (void)ensureProperZOrderInAwayView:(SBAwayView *)awayView {
    if (!awayView) return;
    UIView *lockBar = [self stockLockBarInAwayView:awayView];

    if (self.expandedOverlay && self.expandedOverlay.superview == awayView) {
        UIView *bulletinView = [self stockBulletinViewInAwayView:awayView];
        UIView *dateView = [self stockDateViewInAwayView:awayView];
        if (bulletinView && bulletinView.superview == awayView) {
            [awayView insertSubview:self.expandedOverlay aboveSubview:bulletinView];
        } else if (dateView && dateView.superview == awayView) {
            [awayView insertSubview:self.expandedOverlay aboveSubview:dateView];
        }
        // Keep stock Slide-to-Unlock bar above expandedOverlay so user can always unlock directly
        if (lockBar && lockBar.superview == awayView) {
            [awayView insertSubview:lockBar aboveSubview:self.expandedOverlay];
        }
    }

    if (self.cardContainer && self.cardContainer.superview == awayView) {
        if (lockBar && lockBar.superview == awayView) {
            [awayView insertSubview:self.cardContainer aboveSubview:lockBar];
        } else if (self.expandedOverlay && self.expandedOverlay.superview == awayView) {
            [awayView insertSubview:self.cardContainer aboveSubview:self.expandedOverlay];
        }
    }

    NSArray *subs = awayView.subviews;
    for (UIView *sub in subs) {
        if ([self isPasscodeView:sub] && sub != [subs lastObject]) {
            [awayView bringSubviewToFront:sub];
            break;
        }
    }
}

- (void)attachToAwayView:(SBAwayView *)awayView {
    if (!awayView) return;
    self.unlockSuppressUntil = 0.0;
    self.passcodeActive = NO;
    [self ensureViewsInAwayView:awayView];
    self.cardContainer.transform = CGAffineTransformIdentity;
    self.cardContainer.alpha = 1.0f;
    self.cardView.userInteractionEnabled = YES;
    if (self.expandedOverlay) {
        self.expandedOverlay.transform = CGAffineTransformIdentity;
        self.expandedArtShadow.transform = CGAffineTransformIdentity;
        self.expandedArtShadow.alpha = 1.0f;
        self.expandedBackdropView.alpha = 1.0f;
        self.expandedDimView.alpha = 1.0f;
    }
    [self hideStockNowPlayingArtInAwayView:awayView];
    [self layoutForAwayView:awayView];
    [self updateOwnViewsVisibility];
    [self refreshNowPlayingAnimated:NO];
}

- (void)layoutForAwayView:(SBAwayView *)awayView {
    if (!awayView || !self.cardContainer || self.isAdjustingLayout) return;
    self.isAdjustingLayout = YES;

    CGRect bounds = awayView.bounds;
    if (bounds.size.width < 100.0f || bounds.size.height < 100.0f) {
        bounds = [UIScreen mainScreen].bounds;
    }
    CGFloat w = bounds.size.width;

    if (CGAffineTransformIsIdentity(self.cardContainer.transform)) {
        self.cardContainer.frame = bounds;
    }

    BOOL hasNotifs = [self hasVisibleStockNotificationsInAwayView:awayView];
    self.notificationsActive = hasNotifs;

    CGFloat lockBarTop = [self stockLockBarTopYForAwayView:awayView bounds:bounds];
    CGFloat cardH = 114.0f;
    CGFloat lowCardY = floorf((float)(lockBarTop - 8.0f - cardH));
    CGRect targetCardFrame = [self targetCardFrameForAwayView:awayView bounds:bounds hasNotifs:hasNotifs expanded:self.isExpanded];
    UIImage *cardBg = (self.isExpanded && self.cachedArtBlur) ? self.cachedArtBlur : self.cachedWallpaperBlur;

    if (CGAffineTransformIsIdentity(self.cardView.transform)) {
        if (!CGRectEqualToRect(self.cardView.frame, targetCardFrame)) {
            self.cardView.frame = targetCardFrame;
        }
        if (cardBg) [self.cardView updateBackdropImage:cardBg screenBounds:bounds];
    } else if (cardBg) {
        [self.cardView updateBackdropImage:cardBg screenBounds:bounds];
    }

    // If stock notifications and Music Card are both visible (not expanded),
    // keep stock bulletin list cleanly above the Music Card (below the stock clock).
    if (self.cardVisible && !self.isExpanded && hasNotifs && !self.passcodeActive && ![self isUnlockSuppressed]) {
        UIView *bv = [self stockBulletinViewInAwayView:awayView];
        if (bv && !bv.hidden) {
            CGFloat dateBottom = [self stockDateBottomYForAwayView:awayView];
            CGFloat notifBottomMax = targetCardFrame.origin.y - 6.0f;
            CGFloat notifH = MAX(48.0f, notifBottomMax - dateBottom);
            CGRect curBV = bv.frame;
            bv.clipsToBounds = YES;
            if (CGRectGetMaxY(curBV) > notifBottomMax + 1.0f || curBV.origin.y < dateBottom - 1.0f) {
                bv.frame = CGRectMake(curBV.origin.x, dateBottom, curBV.size.width > 0.0f ? curBV.size.width : w, notifH);
                [bv setNeedsLayout];
            }
        }
    }

    // Expanded Album Art overlay geometry
    if (self.expandedOverlay) {
        if (CGAffineTransformIsIdentity(self.expandedOverlay.transform)) {
            self.expandedOverlay.frame = bounds;
            self.expandedBackdropView.frame = bounds;
            self.expandedDimView.frame = bounds;
        }

        CGFloat artTopMin = 26.0f;
        CGFloat spaceBetween = MAX(80.0f, lowCardY - artTopMin);
        CGFloat padV = 12.0f;
        CGFloat availH = MAX(86.0f, spaceBetween - padV * 2.0f);
        CGFloat artSide = floorf((float)MIN(w - 84.0f, availH));
        artSide = MAX(86.0f, MIN(196.0f, artSide));
        CGFloat artX = floorf((float)((w - artSide) * 0.5f));
        CGFloat artY = floorf((float)(artTopMin + (spaceBetween - artSide) * 0.5f));
        if (CGAffineTransformIsIdentity(self.expandedArtShadow.transform)) {
            self.expandedArtShadow.frame = CGRectMake(artX, artY, artSide, artSide);
            self.expandedArtView.frame = self.expandedArtShadow.bounds;
            self.expandedArtShadow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.expandedArtShadow.bounds cornerRadius:16.0f].CGPath;
        }
    }

    [self ensureProperZOrderInAwayView:awayView];
    self.isAdjustingLayout = NO;
}

- (void)captureWallpaperBackdropIfNeeded:(BOOL)force {
    if (!self.awayView) return;
    if (!force && self.cachedWallpaperBlur) return;

    [self hideStockNowPlayingArtInAwayView:self.awayView];
    UIImage *blur = LMC18BlurredLockWallpaper(self.awayView, self.cardContainer, self.expandedOverlay);
    if (blur) {
        self.cachedWallpaperBlur = blur;
        CGRect sb = self.awayView.bounds;
        if (sb.size.width < 100.0f) sb = [UIScreen mainScreen].bounds;
        if (!self.isExpanded) {
            [self.cardView updateBackdropImage:blur screenBounds:sb];
        }
    }
}

#pragma mark - Now Playing Extraction & Debounced Hide

- (SBMediaController *)mediaController {
    Class mcCls = NSClassFromString(@"SBMediaController");
    if (mcCls && [mcCls respondsToSelector:@selector(sharedInstance)]) {
        return [mcCls sharedInstance];
    }
    return nil;
}

- (NSDictionary *)nowPlayingInfoFromMediaController:(SBMediaController *)mc {
    if (!mc) return nil;
    if ([mc respondsToSelector:@selector(_nowPlayingInfo)]) {
        NSDictionary *d = [mc _nowPlayingInfo];
        if ([d isKindOfClass:[NSDictionary class]]) return d;
    }
    @try {
        id d = [mc valueForKey:@"_nowPlayingInfo"];
        if ([d isKindOfClass:[NSDictionary class]]) return (NSDictionary *)d;
    } @catch (NSException *e) {
    }
    return nil;
}

- (BOOL)isUsingIPodMusicPlayer:(SBMediaController *)mc nowPlayingInfo:(NSDictionary *)info {
    NSString *appID = nil;
    if (mc && [mc respondsToSelector:@selector(nowPlayingApplication)]) {
        SBApplication *app = [mc nowPlayingApplication];
        if (app && [app respondsToSelector:@selector(displayIdentifier)]) {
            appID = [app displayIdentifier];
        }
    }
    if (appID.length > 0) {
        return ([appID isEqualToString:@"com.apple.mobileipod"] || [appID isEqualToString:@"com.apple.Music"]);
    }
    MPMusicPlayerController *ipod = [MPMusicPlayerController iPodMusicPlayer];
    MPMediaItem *item = ipod ? ipod.nowPlayingItem : nil;
    if (!item) return NO;
    if (ipod.playbackState == MPMusicPlaybackStatePlaying) return YES;

    NSString *infoTitle = nil;
    if (info) {
        id t = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoTitle"];
        if ([t isKindOfClass:[NSString class]]) infoTitle = (NSString *)t;
    }
    if (infoTitle.length == 0 && mc && [mc respondsToSelector:@selector(nowPlayingTitle)]) {
        infoTitle = [mc nowPlayingTitle];
    }
    id ipodTitleObj = [item valueForProperty:MPMediaItemPropertyTitle];
    NSString *ipodTitle = [ipodTitleObj isKindOfClass:[NSString class]] ? (NSString *)ipodTitleObj : nil;
    if (infoTitle.length > 0 && ipodTitle.length > 0 && ![infoTitle isEqualToString:ipodTitle]) {
        return NO;
    }
    return YES;
}

- (void)refreshNowPlayingAnimated:(BOOL)animated {
    if (!self.awayView || !self.cardView || [self isUnlockSuppressed]) return;

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    BOOL screenAwake = [self resolveScreenAwake];
    SBMediaController *mc = [self mediaController];
    NSDictionary *info = [self nowPlayingInfoFromMediaController:mc];
    BOOL useIPod = [self isUsingIPodMusicPlayer:mc nowPlayingInfo:info];
    MPMusicPlayerController *ipod = useIPod ? [MPMusicPlayerController iPodMusicPlayer] : nil;
    MPMediaItem *ipodItem = ipod ? ipod.nowPlayingItem : nil;

    BOOL isPlaying = NO;
    if (mc && [mc respondsToSelector:@selector(isPlaying)]) {
        isPlaying = [mc isPlaying];
    } else if (ipod) {
        isPlaying = (ipod.playbackState == MPMusicPlaybackStatePlaying);
    }

    BOOL hasTrack = NO;
    if (mc && [mc respondsToSelector:@selector(hasTrack)]) hasTrack = [mc hasTrack];
    if (!hasTrack && ipodItem != nil) hasTrack = YES;

    NSString *title = nil;
    NSString *artist = nil;
    double duration = 0.0;
    double ipodElapsed = 0.0;
    BOOL ipodHasValid = NO;

    if (ipodItem) {
        id t = [ipodItem valueForProperty:MPMediaItemPropertyTitle];
        if ([t isKindOfClass:[NSString class]]) title = (NSString *)t;
        id a = [ipodItem valueForProperty:MPMediaItemPropertyArtist];
        if ([a isKindOfClass:[NSString class]]) artist = (NSString *)a;
        id d = [ipodItem valueForProperty:MPMediaItemPropertyPlaybackDuration];
        if ([d isKindOfClass:[NSNumber class]]) duration = [(NSNumber *)d doubleValue];
        NSTimeInterval cur = ipod.currentPlaybackTime;
        if (isfinite(cur) && cur >= 0.0) {
            ipodElapsed = cur;
            ipodHasValid = YES;
        }
    }

    if (title.length == 0 && info) {
        id t = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoTitle"];
        if ([t isKindOfClass:[NSString class]]) title = (NSString *)t;
    }
    if (title.length == 0 && mc && [mc respondsToSelector:@selector(nowPlayingTitle)]) title = [mc nowPlayingTitle];

    if (artist.length == 0 && info) {
        id a = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoArtist"];
        if ([a isKindOfClass:[NSString class]]) artist = (NSString *)a;
    }
    if (artist.length == 0 && mc && [mc respondsToSelector:@selector(nowPlayingArtist)]) artist = [mc nowPlayingArtist];

    if (duration <= 0.0 && info) {
        id d = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoDuration"];
        if (!d) d = [info objectForKey:@"playbackDuration"];
        if ([d isKindOfClass:[NSNumber class]]) duration = [(NSNumber *)d doubleValue];
    }

    double rate = 1.0;
    double mrRawElapsed = 0.0;
    double mrComputedElapsed = 0.0;
    BOOL mrHasElapsed = NO;
    BOOL mrHasValidTimestamp = NO;
    if (info) {
        id rateObj = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoPlaybackRate"];
        if ([rateObj isKindOfClass:[NSNumber class]]) {
            double r = [(NSNumber *)rateObj doubleValue];
            if (isfinite(r) && r > 0.0) rate = r;
        }
        id e = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoElapsedTime"];
        if (!e) e = [info objectForKey:@"MPNowPlayingInfoPropertyElapsedPlaybackTime"];
        if ([e isKindOfClass:[NSNumber class]]) {
            double val = [(NSNumber *)e doubleValue];
            if (isfinite(val) && val >= 0.0) {
                mrRawElapsed = val;
                mrComputedElapsed = val;
                mrHasElapsed = YES;
                if (isPlaying) {
                    id ts = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoTimestamp"];
                    if ([ts isKindOfClass:[NSDate class]]) {
                        NSTimeInterval delta = [[NSDate date] timeIntervalSinceDate:(NSDate *)ts];
                        if (delta >= -1.0 && delta < 86400.0) {
                            mrComputedElapsed = MAX(0.0, val + MAX(0.0, delta) * rate);
                            mrHasValidTimestamp = YES;
                        }
                    } else if ([ts isKindOfClass:[NSNumber class]]) {
                        double tsVal = [(NSNumber *)ts doubleValue];
                        double delta = now - tsVal;
                        if (delta >= -1.0 && delta < 86400.0) {
                            mrComputedElapsed = MAX(0.0, val + MAX(0.0, delta) * rate);
                            mrHasValidTimestamp = YES;
                        }
                    }
                }
            }
        }
    }

    if (title.length > 0) hasTrack = YES;
    if (hasTrack) self.forceShowCard = NO;

    BOOL shouldShow = (hasTrack || isPlaying || self.forceShowCard);

    if (shouldShow) {
        [self.pendingHideTimer invalidate];
        self.pendingHideTimer = nil;
        if (!self.cardVisible || !self.cachedWallpaperBlur) {
            [self hideStockNowPlayingArtInAwayView:self.awayView];
            [self captureWallpaperBackdropIfNeeded:NO];
        }

        NSData *mrArtData = nil;
        if (info) {
            id ad = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoArtworkData"];
            if ([ad isKindOfClass:[NSData class]]) mrArtData = (NSData *)ad;
        }
        NSString *trackKey = [NSString stringWithFormat:@"%@|%@|%lu",
                              title ? title : @"",
                              artist ? artist : @"",
                              (unsigned long)(mrArtData ? mrArtData.length : 0)];

        BOOL trackChanged = ![trackKey isEqualToString:self.lastTrackKey];
        if (trackChanged) {
            self.lastTrackKey = trackKey;
            self.anchorTrackKey = trackKey;
            self.hasTimeAnchor = NO;
            self.seekLockUntil = 0.0;

            UIImage *artImg = nil;
            if (ipodItem) {
                MPMediaItemArtwork *art = [ipodItem valueForProperty:MPMediaItemPropertyArtwork];
                if (art) artImg = [art imageWithSize:CGSizeMake(200.0f, 200.0f)];
            }
            if (!artImg && mrArtData && mrArtData.length > 0) {
                artImg = [UIImage imageWithData:mrArtData];
            }
            self.cachedArtwork = artImg;
            self.cachedArtBlur = artImg ? LMC18BlurredImageFromImage(artImg, [UIScreen mainScreen].bounds.size) : nil;
            [self.cardView updateTitle:title artist:artist artwork:artImg];

            UIImage *newBigArt = artImg ? artImg : LMC18PlaceholderArtworkImage();
            UIImage *newBigBg = self.cachedArtBlur ? self.cachedArtBlur : self.cachedWallpaperBlur;
            if (self.isExpanded && self.expandedArtView) {
                [UIView transitionWithView:self.expandedArtView
                                  duration:0.28
                                   options:(UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction)
                                animations:^{
                    self.expandedArtView.image = newBigArt;
                } completion:nil];
                if (self.expandedBackdropView) {
                    [UIView transitionWithView:self.expandedBackdropView
                                      duration:0.32
                                       options:(UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction)
                                    animations:^{
                        self.expandedBackdropView.image = newBigBg;
                    } completion:nil];
                }
            } else {
                if (self.expandedArtView) self.expandedArtView.image = newBigArt;
                if (self.expandedBackdropView) self.expandedBackdropView.image = newBigBg;
            }
            if (self.isExpanded && self.cachedArtBlur && self.awayView) {
                CGRect sb = self.awayView.bounds;
                if (sb.size.width < 100.0f) sb = [UIScreen mainScreen].bounds;
                [self.cardView updateBackdropImage:self.cachedArtBlur screenBounds:sb];
            }
        }

        // Compute smooth, drift-free elapsed time across iPod & all 3rd-party apps
        double elapsed = 0.0;
        if (![trackKey isEqualToString:self.anchorTrackKey]) {
            self.anchorTrackKey = trackKey;
            self.hasTimeAnchor = NO;
            self.seekLockUntil = 0.0;
        }

        // Handle Play <-> Pause transitions cleanly so paused wall-clock time never causes a jump
        if (self.hasTimeAnchor) {
            if (self.lastKnownPlaying && !isPlaying) {
                self.lastAnchorElapsed = self.lastAnchorElapsed + MAX(0.0, (now - self.lastAnchorMonoTime) * self.lastKnownRate);
                self.lastAnchorMonoTime = now;
            } else if (!self.lastKnownPlaying && isPlaying) {
                self.lastAnchorMonoTime = now;
            }
        }

        double candidateElapsed = ipodHasValid ? ipodElapsed : (mrHasElapsed ? mrComputedElapsed : 0.0);
        BOOL hasCandidate = (ipodHasValid || mrHasElapsed);

        if (now < self.seekLockUntil) {
            double expected = self.seekLockTarget + (isPlaying ? MAX(0.0, (now - self.seekLockStartTime) * rate) : 0.0);
            if (hasCandidate && (now - self.seekLockStartTime) >= 0.28 && fabs(candidateElapsed - expected) <= 1.1) {
                self.seekLockUntil = 0.0;
                elapsed = candidateElapsed;
                self.lastReportedRawElapsed = ipodHasValid ? ipodElapsed : mrRawElapsed;
                self.lastAnchorElapsed = elapsed;
                self.lastAnchorMonoTime = now;
                self.hasTimeAnchor = YES;
            } else {
                elapsed = expected;
            }
        } else if (useIPod && ipodHasValid) {
            if (!self.hasTimeAnchor || fabs(ipodElapsed - self.lastReportedRawElapsed) > 0.05) {
                self.lastReportedRawElapsed = ipodElapsed;
                self.lastAnchorElapsed = ipodElapsed;
                self.lastAnchorMonoTime = now;
                self.hasTimeAnchor = YES;
                elapsed = ipodElapsed;
            } else if (isPlaying) {
                if (mrHasElapsed && mrHasValidTimestamp && fabs(mrComputedElapsed - self.lastAnchorElapsed) < 3.0) {
                    elapsed = mrComputedElapsed;
                } else {
                    elapsed = self.lastAnchorElapsed + MAX(0.0, (now - self.lastAnchorMonoTime) * rate);
                }
            } else {
                elapsed = ipodElapsed;
                self.lastAnchorElapsed = ipodElapsed;
                self.lastAnchorMonoTime = now;
            }
        } else if (mrHasElapsed) {
            if (mrHasValidTimestamp) {
                elapsed = mrComputedElapsed;
                self.lastReportedRawElapsed = mrRawElapsed;
                self.lastAnchorElapsed = elapsed;
                self.lastAnchorMonoTime = now;
                self.hasTimeAnchor = YES;
            } else {
                if (!self.hasTimeAnchor || fabs(mrRawElapsed - self.lastReportedRawElapsed) > 0.5) {
                    self.lastReportedRawElapsed = mrRawElapsed;
                    self.lastAnchorElapsed = mrRawElapsed;
                    self.lastAnchorMonoTime = now;
                    self.hasTimeAnchor = YES;
                    elapsed = mrRawElapsed;
                } else if (isPlaying) {
                    elapsed = self.lastAnchorElapsed + MAX(0.0, (now - self.lastAnchorMonoTime) * rate);
                } else {
                    elapsed = self.lastAnchorElapsed;
                }
            }
        } else if (self.hasTimeAnchor) {
            if (isPlaying) {
                elapsed = self.lastAnchorElapsed + MAX(0.0, (now - self.lastAnchorMonoTime) * rate);
            } else {
                elapsed = self.lastAnchorElapsed;
            }
        }

        if (duration > 0.0) {
            if (elapsed > duration) elapsed = duration;
        }
        if (elapsed < 0.0 || !isfinite(elapsed)) elapsed = 0.0;

        self.currentTrackTitle = title;

        BOOL shuffleOn = self.shuffleActive;
        if (useIPod && ipod) {
            MPMusicShuffleMode sm = ipod.shuffleMode;
            shuffleOn = (sm == MPMusicShuffleModeSongs || sm == MPMusicShuffleModeAlbums);
        } else if (info) {
            id smObj = [info objectForKey:@"kMRMediaRemoteNowPlayingInfoShuffleMode"];
            if ([smObj isKindOfClass:[NSNumber class]]) {
                shuffleOn = ([(NSNumber *)smObj intValue] > 1);
            }
        }
        self.shuffleActive = shuffleOn;

        self.lastKnownPlaying = isPlaying;
        self.lastKnownRate = rate;

        [self.cardView updateIsPlaying:isPlaying waveformAllowed:screenAwake];
        [self.cardView updateElapsed:elapsed duration:duration];
        [self.cardView updateShuffleEnabled:shuffleOn];
        [self setCardVisible:YES animated:animated];
        [self syncAwayDateTitleVisibilityInDateView:[self stockDateViewInAwayView:self.awayView]];
        [self updateProgressTimerRunning:(isPlaying && screenAwake)];
    } else {
        self.currentTrackTitle = nil;
        self.lastKnownPlaying = NO;
        if (self.cardVisible || self.isExpanded) {
            NSTimeInterval delay = (now < self.trackChangeGraceUntil) ? 1.25 : 0.85;
            if (!self.pendingHideTimer) {
                self.pendingHideTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                                         target:self
                                                                       selector:@selector(onPendingHideTimerFired)
                                                                       userInfo:nil
                                                                        repeats:NO];
            }
            return;
        }
        [self performActualHideAnimated:animated];
    }
}

- (void)onPendingHideTimerFired {
    [self.pendingHideTimer invalidate];
    self.pendingHideTimer = nil;
    if ([self isUnlockSuppressed]) return;

    SBMediaController *mc = [self mediaController];
    BOOL isPlaying = (mc && [mc respondsToSelector:@selector(isPlaying)]) ? [mc isPlaying] : NO;
    BOOL hasTrack = (mc && [mc respondsToSelector:@selector(hasTrack)]) ? [mc hasTrack] : NO;
    MPMusicPlayerController *ipod = [MPMusicPlayerController iPodMusicPlayer];
    if (!hasTrack && ipod && ipod.nowPlayingItem != nil) hasTrack = YES;

    if (hasTrack || isPlaying || self.forceShowCard) {
        [self refreshNowPlayingAnimated:NO];
    } else {
        [self performActualHideAnimated:YES];
    }
}

- (void)performActualHideAnimated:(BOOL)animated {
    self.currentTrackTitle = nil;
    if (self.isExpanded) [self setExpanded:NO animated:animated];
    [self.cardView updateIsPlaying:NO waveformAllowed:NO];
    [self setCardVisible:NO animated:animated];
    [self syncAwayDateTitleVisibilityInDateView:[self stockDateViewInAwayView:self.awayView]];
    [self updateProgressTimerRunning:NO];
}

- (void)setCardVisible:(BOOL)visible animated:(BOOL)animated {
    if (self.cardVisible == visible && self.cardView.hidden == !visible && self.cardContainer.hidden == !visible) return;
    self.cardVisible = visible;
    if (self.passcodeActive || [self isUnlockSuppressed]) {
        self.cardContainer.hidden = YES;
        self.cardView.hidden = YES;
        return;
    }
    if (visible) {
        [self layoutForAwayView:self.awayView];
        self.cardContainer.hidden = NO;
        self.cardView.hidden = NO;
        if (!animated) {
            self.cardView.alpha = 1.0f;
            self.cardView.transform = CGAffineTransformIdentity;
            return;
        }
        self.cardView.alpha = 0.0f;
        self.cardView.transform = CGAffineTransformMakeScale(0.95f, 0.95f);
        LMC18FluidAnimate(0.28, ^{
            self.cardView.alpha = 1.0f;
            self.cardView.transform = CGAffineTransformIdentity;
        }, nil);
    } else {
        [self.cardView hideVolumeBarAnimated:NO];
        if (!animated) {
            self.cardView.alpha = 0.0f;
            self.cardView.hidden = YES;
            self.cardContainer.hidden = YES;
            [self.awayView setNeedsLayout];
            [self layoutForAwayView:self.awayView];
            return;
        }
        LMC18FluidAnimate(0.22, ^{
            self.cardView.alpha = 0.0f;
            self.cardView.transform = CGAffineTransformMakeScale(0.95f, 0.95f);
        }, ^(BOOL finished) {
            if (!self.cardVisible) {
                self.cardView.hidden = YES;
                self.cardContainer.hidden = YES;
                self.cardView.transform = CGAffineTransformIdentity;
                [self.awayView setNeedsLayout];
                [self layoutForAwayView:self.awayView];
            }
        });
    }
}

- (void)updateProgressTimerRunning:(BOOL)running {
    if (running) {
        if (!self.progressTimer) {
            self.progressTimer = [NSTimer timerWithTimeInterval:0.25
                                                         target:self
                                                       selector:@selector(onProgressTick)
                                                       userInfo:nil
                                                        repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self.progressTimer forMode:NSRunLoopCommonModes];
        }
    } else {
        [self.progressTimer invalidate];
        self.progressTimer = nil;
    }
}

- (void)onProgressTick {
    if (![self resolveScreenAwake] || !self.cardVisible) {
        [self updateProgressTimerRunning:NO];
        return;
    }
    [self refreshNowPlayingAnimated:NO];
}

#pragma mark - Expand / Collapse Album Art Mode (0.48s / 0.44s)

- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated {
    if (!self.expandedOverlay || !self.cardView) return;
    if (self.isExpanded == expanded) return;
    self.isExpanded = expanded;
    LMC18RestartLockScreenDimTimer();

    CGRect sb = (self.awayView && self.awayView.bounds.size.width >= 100.0f) ? self.awayView.bounds : [UIScreen mainScreen].bounds;
    BOOL hasNotifs = [self hasVisibleStockNotificationsInAwayView:self.awayView];

    if (expanded) {
        CGRect preCardFrame = self.cardView.frame;
        [self layoutForAwayView:self.awayView];
        [self ensureProperZOrderInAwayView:self.awayView];

        CGRect targetExpandedCardFrame = [self targetCardFrameForAwayView:self.awayView bounds:sb hasNotifs:hasNotifs expanded:YES];
        UIImage *expandedBg = self.cachedArtBlur ? self.cachedArtBlur : self.cachedWallpaperBlur;
        self.expandedArtView.image = self.cachedArtwork ? self.cachedArtwork : LMC18PlaceholderArtworkImage();
        self.expandedBackdropView.image = expandedBg;
        [self.cardView setExpandedMode:YES animated:animated];

        self.expandedOverlay.hidden = NO;
        self.expandedOverlay.transform = CGAffineTransformIdentity;
        self.expandedArtShadow.alpha = 1.0f;
        self.expandedBackdropView.alpha = 1.0f;
        self.expandedDimView.alpha = 1.0f;

        if (!animated) {
            self.expandedOverlay.alpha = 1.0f;
            self.expandedArtShadow.transform = CGAffineTransformIdentity;
            self.cardView.frame = targetExpandedCardFrame;
            if (expandedBg) [self.cardView updateBackdropImage:expandedBg screenBounds:sb];
            return;
        }

        self.cardView.frame = preCardFrame;
        self.expandedOverlay.alpha = 0.0f;
        self.expandedArtShadow.transform = CGAffineTransformConcat(
            CGAffineTransformMakeScale(0.76f, 0.76f),
            CGAffineTransformMakeTranslation(0.0f, 28.0f));
        LMC18SmoothAnimate(0.48, ^{
            self.expandedOverlay.alpha = 1.0f;
            self.expandedArtShadow.transform = CGAffineTransformIdentity;
            self.cardView.frame = targetExpandedCardFrame;
            if (expandedBg) [self.cardView updateBackdropImage:expandedBg screenBounds:sb];
        }, nil);
    } else {
        [self.cardView setExpandedMode:NO animated:animated];
        CGRect targetCollapsedCardFrame = [self targetCardFrameForAwayView:self.awayView bounds:sb hasNotifs:hasNotifs expanded:NO];

        if (!animated) {
            self.expandedOverlay.alpha = 0.0f;
            self.expandedOverlay.hidden = YES;
            self.expandedArtShadow.transform = CGAffineTransformIdentity;
            self.cardView.frame = targetCollapsedCardFrame;
            if (self.cachedWallpaperBlur) [self.cardView updateBackdropImage:self.cachedWallpaperBlur screenBounds:sb];
            [self layoutForAwayView:self.awayView];
            return;
        }

        LMC18SmoothAnimate(0.44, ^{
            self.expandedOverlay.alpha = 0.0f;
            self.expandedArtShadow.transform = CGAffineTransformConcat(
                CGAffineTransformMakeScale(0.78f, 0.78f),
                CGAffineTransformMakeTranslation(0.0f, 26.0f));
            self.cardView.frame = targetCollapsedCardFrame;
            if (self.cachedWallpaperBlur) [self.cardView updateBackdropImage:self.cachedWallpaperBlur screenBounds:sb];
        }, ^(BOOL finished) {
            if (!self.isExpanded) {
                self.expandedOverlay.hidden = YES;
                self.expandedArtShadow.transform = CGAffineTransformIdentity;
                [self.awayView setNeedsLayout];
                [self layoutForAwayView:self.awayView];
            }
        });
    }
}

- (void)onExpandedOverlayTapped {
    [self setExpanded:NO animated:YES];
}

#pragma mark - Lock Screen Lifecycle

- (void)handleScreenWake {
    BOOL wasAwake = self.isScreenAwake;
    self.unlockSuppressUntil = 0.0;
    self.isScreenAwake = YES;
    if (!wasAwake) {
        self.seekLockUntil = 0.0;
        self.hasTimeAnchor = NO;
    }
    if (!wasAwake && self.awayView) {
        [self attachToAwayView:self.awayView];
    } else if (self.awayView) {
        [self layoutForAwayView:self.awayView];
        [self refreshNowPlayingAnimated:NO];
    }
}

- (void)handleScreenDim {
    self.isScreenAwake = NO;
    self.forceShowCard = NO;
    self.seekLockUntil = 0.0;
    [self updateProgressTimerRunning:NO];
    [self.cardView.waveformView setAnimating:NO];
    [self.cardView hideVolumeBarAnimated:NO];
}

- (void)handleUnlockStarting {
    self.unlockSuppressUntil = CFAbsoluteTimeGetCurrent() + 0.75;
    self.isScreenAwake = NO;
    self.forceShowCard = NO;
    self.seekLockUntil = 0.0;
    self.hasTimeAnchor = NO;
    [self.pendingHideTimer invalidate];
    self.pendingHideTimer = nil;
    [self updateProgressTimerRunning:NO];
    [self.cardView.waveformView setAnimating:NO];
    [self.cardView hideVolumeBarAnimated:NO];

    self.cardContainer.hidden = YES;
    self.cardView.alpha = 0.0f;
    self.cardView.hidden = YES;
    self.cardVisible = NO;
    self.cardView.transform = CGAffineTransformIdentity;
    self.cardView.userInteractionEnabled = YES;
    [self.cardView setExpandedMode:NO animated:NO];
    if (self.expandedOverlay) {
        self.expandedOverlay.alpha = 0.0f;
        self.expandedOverlay.hidden = YES;
        self.isExpanded = NO;
    }
}

- (void)handleUnlockCancelled {
    self.unlockSuppressUntil = 0.0;
    self.isScreenAwake = YES;
    self.passcodeActive = NO;
    self.cardContainer.transform = CGAffineTransformIdentity;
    self.cardContainer.alpha = 1.0f;
    self.cardView.userInteractionEnabled = YES;
    if (self.expandedOverlay) {
        self.expandedOverlay.transform = CGAffineTransformIdentity;
        self.expandedArtShadow.transform = CGAffineTransformIdentity;
        self.expandedArtShadow.alpha = 1.0f;
        self.expandedBackdropView.alpha = 1.0f;
        self.expandedDimView.alpha = 1.0f;
    }
    if (self.awayView) [self layoutForAwayView:self.awayView];
    [self updateOwnViewsVisibility];
    [self refreshNowPlayingAnimated:YES];
}

- (void)handleUnlocked {
    [self handleUnlockStarting];
}

- (void)handleDoubleTapHomeOnLockScreen {
    if (!self.awayView || !self.cardView || self.passcodeActive) return;
    if (self.cardVisible) {
        [UIView animateWithDuration:0.10 animations:^{
            self.cardView.transform = CGAffineTransformMakeScale(1.025f, 1.025f);
        } completion:^(BOOL finished) {
            LMC18FluidAnimate(0.24, ^{
                self.cardView.transform = CGAffineTransformIdentity;
            }, nil);
        }];
    } else {
        self.forceShowCard = YES;
        [self refreshNowPlayingAnimated:YES];
    }
}

#pragma mark - LMC18NowPlayingCardDelegate

- (void)cardDidTapArtwork:(LMC18NowPlayingCardView *)card {
    [self setExpanded:!self.isExpanded animated:YES];
}

- (void)cardDidTapPrev:(LMC18NowPlayingCardView *)card {
    self.trackChangeGraceUntil = CFAbsoluteTimeGetCurrent() + 1.5;
    self.seekLockUntil = 0.0;
    self.hasTimeAnchor = NO;
    SBMediaController *mc = [self mediaController];
    if (mc && [mc respondsToSelector:@selector(changeTrack:)]) {
        [mc changeTrack:-1];
    } else {
        [[MPMusicPlayerController iPodMusicPlayer] skipToPreviousItem];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingAnimated:NO];
    });
}

- (void)cardDidTapPlayPause:(LMC18NowPlayingCardView *)card {
    self.trackChangeGraceUntil = CFAbsoluteTimeGetCurrent() + 1.0;
    self.seekLockUntil = 0.0;
    SBMediaController *mc = [self mediaController];
    if (mc && [mc respondsToSelector:@selector(togglePlayPause)]) {
        [mc togglePlayPause];
    } else {
        MPMusicPlayerController *ipod = [MPMusicPlayerController iPodMusicPlayer];
        if (ipod.playbackState == MPMusicPlaybackStatePlaying) {
            [ipod pause];
        } else {
            [ipod play];
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingAnimated:NO];
    });
}

- (void)cardDidTapNext:(LMC18NowPlayingCardView *)card {
    self.trackChangeGraceUntil = CFAbsoluteTimeGetCurrent() + 1.5;
    self.seekLockUntil = 0.0;
    self.hasTimeAnchor = NO;
    SBMediaController *mc = [self mediaController];
    if (mc && [mc respondsToSelector:@selector(changeTrack:)]) {
        [mc changeTrack:1];
    } else {
        [[MPMusicPlayerController iPodMusicPlayer] skipToNextItem];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingAnimated:NO];
    });
}

- (void)card:(LMC18NowPlayingCardView *)card didSeekToFraction:(float)fraction {
    double dur = card.trackDuration;
    if (dur <= 0.5) return;
    double target = MAX(0.0, MIN(dur - 0.25, (double)fraction * dur));
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();

    // Prevent accidental duplicate seek commands within 0.25s
    if ((now - self.lastSeekSentTime) < 0.25 && fabs(target - self.lastSeekSentTarget) < 0.5) {
        return;
    }
    self.lastSeekSentTime = now;
    self.lastSeekSentTarget = target;

    // Lock scrubber UI smoothly to target while audio player flushes & seeks
    self.seekLockStartTime = now;
    self.seekLockTarget = target;
    self.seekLockUntil = now + 0.85;
    self.lastAnchorElapsed = target;
    self.lastAnchorMonoTime = now;
    self.lastReportedRawElapsed = target;
    self.hasTimeAnchor = YES;
    [self.cardView updateElapsed:target duration:dur];

    SBMediaController *mc = [self mediaController];
    NSDictionary *info = [self nowPlayingInfoFromMediaController:mc];
    if ([self isUsingIPodMusicPlayer:mc nowPlayingInfo:info]) {
        MPMusicPlayerController *ipod = [MPMusicPlayerController iPodMusicPlayer];
        if (ipod) ipod.currentPlaybackTime = target;
    } else {
        LMC18TryMediaRemoteSetElapsedTime(target);
    }
}

- (void)cardDidTapShuffle:(LMC18NowPlayingCardView *)card {
    self.trackChangeGraceUntil = CFAbsoluteTimeGetCurrent() + 1.0;
    SBMediaController *mc = [self mediaController];
    NSDictionary *info = [self nowPlayingInfoFromMediaController:mc];
    BOOL useIPod = [self isUsingIPodMusicPlayer:mc nowPlayingInfo:info];
    BOOL nextShuffle = !self.shuffleActive;

    if (useIPod) {
        MPMusicPlayerController *ipod = [MPMusicPlayerController iPodMusicPlayer];
        if (ipod) {
            MPMusicShuffleMode cur = ipod.shuffleMode;
            BOOL curOn = (cur == MPMusicShuffleModeSongs || cur == MPMusicShuffleModeAlbums);
            nextShuffle = !curOn;
            ipod.shuffleMode = nextShuffle ? MPMusicShuffleModeSongs : MPMusicShuffleModeOff;
        }
    } else if (mc && [mc respondsToSelector:@selector(toggleShuffle)]) {
        [mc toggleShuffle];
    } else {
        MPMusicPlayerController *ipod = [MPMusicPlayerController iPodMusicPlayer];
        if (ipod) {
            ipod.shuffleMode = nextShuffle ? MPMusicShuffleModeSongs : MPMusicShuffleModeOff;
        }
    }

    self.shuffleActive = nextShuffle;
    [self.cardView updateShuffleEnabled:nextShuffle];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingAnimated:NO];
    });
}

- (float)cardCurrentSystemVolume:(LMC18NowPlayingCardView *)card {
    SBMediaController *mc = [self mediaController];
    if (mc && [mc respondsToSelector:@selector(volume)]) return [mc volume];
    return [MPMusicPlayerController iPodMusicPlayer].volume;
}

- (void)card:(LMC18NowPlayingCardView *)card didChangeVolume:(float)volume {
    float v = MAX(0.0f, MIN(1.0f, volume));
    gLMC18SuppressVolumeHUDUntil = CFAbsoluteTimeGetCurrent() + 0.65;
    SBMediaController *mc = [self mediaController];
    if (mc && [mc respondsToSelector:@selector(setVolume:)]) {
        [mc setVolume:v];
    } else {
        [MPMusicPlayerController iPodMusicPlayer].volume = v;
    }
}

@end

// ============================================================================
// SpringBoard Hooks (Only Media Art / Volume HUD / Lock Screen Music Lifecycle)
// ============================================================================

%hook SBAwayDateView

- (void)setTitle:(NSString *)title {
    if (title.length > 0 && [[LMC18MusicCardController sharedController] shouldSuppressAwayDateTitle:title]) {
        %orig(nil);
        [[LMC18MusicCardController sharedController] syncAwayDateTitleVisibilityInDateView:self];
        return;
    }
    %orig;
    [[LMC18MusicCardController sharedController] syncAwayDateTitleVisibilityInDateView:self];
}

- (void)layoutSubviews {
    %orig;
    [[LMC18MusicCardController sharedController] syncAwayDateTitleVisibilityInDateView:self];
}

%end

%hook SBHUDController

- (void)presentHUDView:(id)hud {
    if (CFAbsoluteTimeGetCurrent() < gLMC18SuppressVolumeHUDUntil && LMC18IsVolumeHUDView(hud)) {
        return;
    }
    %orig;
}

- (void)presentHUDView:(id)hud autoDismissWithDelay:(double)delay {
    if (CFAbsoluteTimeGetCurrent() < gLMC18SuppressVolumeHUDUntil && LMC18IsVolumeHUDView(hud)) {
        return;
    }
    %orig;
}

%end

%hook VolumeControl

- (void)_presentVolumeHUDWithMode:(int)mode volume:(float)volume {
    if (CFAbsoluteTimeGetCurrent() < gLMC18SuppressVolumeHUDUntil) {
        return;
    }
    %orig;
}

- (void)increaseVolume {
    gLMC18SuppressVolumeHUDUntil = 0.0;
    %orig;
}

- (void)decreaseVolume {
    gLMC18SuppressVolumeHUDUntil = 0.0;
    %orig;
}

- (void)handleVolumeEvent:(void *)event {
    gLMC18SuppressVolumeHUDUntil = 0.0;
    %orig;
}

%end

%hook SBNowPlayingArtView

- (void)setAlbumArtImage:(UIImage *)image maxSize:(CGSize)maxSize {
    self.hidden = YES;
    self.alpha = 0.0f;
}

- (void)didMoveToSuperview {
    %orig;
    self.hidden = YES;
    self.alpha = 0.0f;
}

- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
    self.alpha = 0.0f;
}

%end

%hook TPBottomLockBar

- (void)unlock {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

%end

%hook SBAwayLockBar

- (void)unlock {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

%end

%hook SBAwayView

- (void)lockBarUnlocked:(id)lockBar {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

- (void)addSubview:(UIView *)view {
    %orig;
    LMC18MusicCardController *ctrl = [LMC18MusicCardController sharedController];
    if (!view) return;
    NSString *cls = NSStringFromClass([view class]);
    if (cls && ([cls rangeOfString:@"NowPlayingArt" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                [cls rangeOfString:@"AlbumArt" options:NSCaseInsensitiveSearch].location != NSNotFound)) {
        view.hidden = YES;
        view.alpha = 0.0f;
        view.userInteractionEnabled = NO;
    } else if (LMC18IsChargingView(view)) {
        view.hidden = YES;
        view.alpha = 0.0f;
        view.backgroundColor = [UIColor clearColor];
        view.userInteractionEnabled = NO;
    } else if ([ctrl isPasscodeView:view]) {
        [ctrl hideStockNowPlayingArtInAwayView:self];
    }
}

- (void)didMoveToWindow {
    %orig;
    LMC18MusicCardController *ctrl = [LMC18MusicCardController sharedController];
    if (self.window && ![ctrl isUnlockSuppressed]) {
        [ctrl attachToAwayView:self];
    }
}

- (void)layoutSubviews {
    %orig;
    LMC18MusicCardController *ctrl = [LMC18MusicCardController sharedController];
    if (ctrl.isAdjustingLayout) return;
    if (ctrl.awayView == nil && self.window && ![ctrl isUnlockSuppressed]) {
        [ctrl attachToAwayView:self];
    }
    if (ctrl.awayView == self) {
        [ctrl hideStockNowPlayingArtInAwayView:self];
        if (![ctrl isUnlockSuppressed]) {
            [ctrl layoutForAwayView:self];
        }
    }
}

- (void)showNowPlayingArt:(BOOL)show {
    %orig(NO);
    [[LMC18MusicCardController sharedController] hideStockNowPlayingArtInAwayView:self];
}

- (void)updateNowPlayingArt {
    %orig;
    LMC18MusicCardController *ctrl = [LMC18MusicCardController sharedController];
    [ctrl hideStockNowPlayingArtInAwayView:self];
    [ctrl refreshNowPlayingAnimated:NO];
}

- (void)setShowingMediaControls:(BOOL)showing {
    if (showing) {
        %orig(NO);
        [[LMC18MusicCardController sharedController] handleDoubleTapHomeOnLockScreen];
        return;
    }
    %orig(showing);
}

// Keep user's Lock Screen wallpaper visible while charging (suppress stock black screen + giant green battery)
- (BOOL)shouldShowChargingView {
    return NO;
}

- (BOOL)isShowingChargingView {
    return NO;
}

- (void)addChargingView {
    [[LMC18MusicCardController sharedController] hideStockNowPlayingArtInAwayView:self];
}

- (void)showChargingView {
    [[LMC18MusicCardController sharedController] hideStockNowPlayingArtInAwayView:self];
}

- (void)showChargingView:(BOOL)show animated:(BOOL)animated {
    %orig(NO, animated);
    [[LMC18MusicCardController sharedController] hideStockNowPlayingArtInAwayView:self];
}

- (void)updateChargingView {
    [[LMC18MusicCardController sharedController] hideStockNowPlayingArtInAwayView:self];
}

%end

%hook SBAwayController

- (void)enableLockScreenBundleWithName:(NSString *)name activationContext:(id)ctx {
    if (name && [name rangeOfString:@"NowPlayingArt" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return;
    }
    %orig;
}

- (void)activatePluginWithName:(NSString *)name {
    if (name && [name rangeOfString:@"NowPlayingArt" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return;
    }
    %orig;
}

- (void)lock {
    [[LMC18MusicCardController sharedController] handleScreenDim];
    %orig;
    SBAwayView *avNow = [self respondsToSelector:@selector(awayView)] ? [self awayView] : nil;
    if (avNow) {
        [[LMC18MusicCardController sharedController] attachToAwayView:avNow];
        if (![self respondsToSelector:@selector(isDimmed)] || [self isDimmed]) {
            [[LMC18MusicCardController sharedController] handleScreenDim];
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SBAwayView *av = [self respondsToSelector:@selector(awayView)] ? [self awayView] : nil;
        if (av) {
            [[LMC18MusicCardController sharedController] attachToAwayView:av];
        }
        if (![self respondsToSelector:@selector(isDimmed)] || [self isDimmed]) {
            [[LMC18MusicCardController sharedController] handleScreenDim];
        } else {
            [[LMC18MusicCardController sharedController] handleScreenWake];
        }
    });
}

- (void)frontLocked:(BOOL)locked animate:(BOOL)animate automatically:(BOOL)automatically {
    if (locked) {
        [[LMC18MusicCardController sharedController] handleScreenDim];
    }
    %orig;
    if (locked) {
        SBAwayView *avNow = [self respondsToSelector:@selector(awayView)] ? [self awayView] : nil;
        if (avNow) {
            [[LMC18MusicCardController sharedController] attachToAwayView:avNow];
            if (![self respondsToSelector:@selector(isDimmed)] || [self isDimmed]) {
                [[LMC18MusicCardController sharedController] handleScreenDim];
            }
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SBAwayView *av = [self respondsToSelector:@selector(awayView)] ? [self awayView] : nil;
            if (av) {
                [[LMC18MusicCardController sharedController] attachToAwayView:av];
            }
            if (![self respondsToSelector:@selector(isDimmed)] || [self isDimmed]) {
                [[LMC18MusicCardController sharedController] handleScreenDim];
            } else {
                [[LMC18MusicCardController sharedController] handleScreenWake];
            }
        });
    }
}

- (void)_undimScreen {
    %orig;
    LMC18MusicCardController *ctrl = [LMC18MusicCardController sharedController];
    if ([ctrl isUnlockSuppressed]) return;
    if ([self respondsToSelector:@selector(isLocked)] && ![self isLocked]) return;
    SBAwayView *av = [self respondsToSelector:@selector(awayView)] ? [self awayView] : nil;
    if (av) {
        [ctrl attachToAwayView:av];
    }
    [ctrl handleScreenWake];
}

- (void)undimScreen {
    %orig;
    LMC18MusicCardController *ctrl = [LMC18MusicCardController sharedController];
    if ([ctrl isUnlockSuppressed]) return;
    if ([self respondsToSelector:@selector(isLocked)] && ![self isLocked]) return;
    SBAwayView *av = [self respondsToSelector:@selector(awayView)] ? [self awayView] : nil;
    if (av) {
        [ctrl attachToAwayView:av];
    }
    [ctrl handleScreenWake];
}

- (void)undimScreenWithDuration:(float)duration {
    %orig;
    LMC18MusicCardController *ctrl = [LMC18MusicCardController sharedController];
    if ([ctrl isUnlockSuppressed]) return;
    if ([self respondsToSelector:@selector(isLocked)] && ![self isLocked]) return;
    SBAwayView *av = [self respondsToSelector:@selector(awayView)] ? [self awayView] : nil;
    if (av) {
        [ctrl attachToAwayView:av];
    }
    [ctrl handleScreenWake];
}

- (void)dimScreen:(BOOL)dim {
    %orig;
    LMC18MusicCardController *ctrl = [LMC18MusicCardController sharedController];
    if (dim) {
        [ctrl handleScreenDim];
    } else {
        if ([ctrl isUnlockSuppressed]) return;
        if ([self respondsToSelector:@selector(isLocked)] && ![self isLocked]) return;
        [ctrl handleScreenWake];
    }
}

- (void)unlockWithSound:(BOOL)sound {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

- (void)unlockWithSound:(BOOL)sound isAutoUnlock:(BOOL)autoUnlock {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

- (void)unlockWithSound:(BOOL)sound alertDisplay:(id)alert {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

- (void)_unlockWithSound:(BOOL)sound isAutoUnlock:(BOOL)autoUnlock {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

- (void)_unlockWithSound:(BOOL)sound isAutoUnlock:(BOOL)autoUnlock unlockType:(int)type {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

- (void)_unlockWithSound:(BOOL)sound isAutoUnlock:(BOOL)autoUnlock unlockSource:(int)source {
    [[LMC18MusicCardController sharedController] handleUnlockStarting];
    %orig;
}

- (void)_finishedUnlockAttemptWithStatus:(BOOL)status {
    %orig;
    if (status) {
        [[LMC18MusicCardController sharedController] handleUnlocked];
    } else {
        [[LMC18MusicCardController sharedController] handleUnlockCancelled];
    }
}

- (void)deviceLockViewCancelButtonPressed:(id)lockView {
    %orig;
    [[LMC18MusicCardController sharedController] handleUnlockCancelled];
}

%end

%hook SBMediaController

- (void)_nowPlayingInfoChanged {
    %orig;
    [[LMC18MusicCardController sharedController] refreshNowPlayingAnimated:YES];
}

- (void)_nowPlayingAppIsPlayingDidChange {
    %orig;
    [[LMC18MusicCardController sharedController] refreshNowPlayingAnimated:YES];
}

%end

// ============================================================================
// Charging Battery Suppression (Keep Lock Screen Wallpaper Visible While Charging)
// ============================================================================
%group LMC18ChargingHooks

%hook SBAwayChargingView

+ (BOOL)shouldShowDeviceBattery {
    return NO;
}

+ (BOOL)shouldShowHeadsetBattery {
    return NO;
}

- (void)addChargingView {
    return;
}

- (void)addHeadsetChargingView {
    return;
}

- (void)updateInterface:(BOOL)force {
    (void)force;
    return;
}

- (void)setHidden:(BOOL)hidden {
    (void)hidden;
    %orig(YES);
}

- (void)setAlpha:(CGFloat)alpha {
    (void)alpha;
    %orig(0.0f);
}

- (void)didMoveToSuperview {
    %orig;
    self.hidden = YES;
    self.alpha = 0.0f;
    self.backgroundColor = [UIColor clearColor];
    self.userInteractionEnabled = NO;
}

%end

%end

%group LMC18BatteryChargingHooks

%hook SBBatteryChargingView

- (void)setHidden:(BOOL)hidden {
    (void)hidden;
    %orig(YES);
}

- (void)setAlpha:(CGFloat)alpha {
    (void)alpha;
    %orig(0.0f);
}

- (void)didMoveToSuperview {
    %orig;
    self.hidden = YES;
    self.alpha = 0.0f;
    self.userInteractionEnabled = NO;
}

%end

%end

%ctor {
    @autoreleasepool {
        %init;
        if (NSClassFromString(@"SBAwayChargingView") != Nil) {
            %init(LMC18ChargingHooks);
        }
        if (NSClassFromString(@"SBBatteryChargingView") != Nil) {
            %init(LMC18BatteryChargingHooks);
        }
    }
}
