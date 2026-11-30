// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>
#import <ImageCaptureCore/ImageCaptureCore.h>

@interface ScannerBrowser : NSObject <ICDeviceBrowserDelegate, ICScannerDeviceDelegate>
@property(nonatomic, strong) ICScannerDevice *scanner;
@property(nonatomic, strong) NSError *error;
@property(nonatomic) BOOL openDriverOnly;
@property(nonatomic) BOOL opened;
@property(nonatomic) BOOL closed;
@end

@implementation ScannerBrowser
- (void)deviceBrowser:(ICDeviceBrowser *)browser didAddDevice:(ICDevice *)device moreComing:(BOOL)more {
    if ([device isKindOfClass:ICScannerDevice.class] && device.name &&
        (!self.openDriverOnly || [device.name isEqualToString:@"Brother DCP-T420W (Open Scanner)"]) &&
        [device.name rangeOfString:@"DCP-T420W" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        self.scanner = (ICScannerDevice *)device;
    }
}
- (void)deviceBrowser:(ICDeviceBrowser *)browser didRemoveDevice:(ICDevice *)device moreGoing:(BOOL)more {
    if (device == self.scanner) self.scanner = nil;
}
- (void)didRemoveDevice:(ICDevice *)device {
    if (device == self.scanner) self.scanner = nil;
}
- (void)device:(ICDevice *)device didOpenSessionWithError:(NSError *)error {
    self.error = error;
    self.opened = !error;
}
- (void)device:(ICDevice *)device didCloseSessionWithError:(NSError *)error {
    if (error) self.error = error;
    self.closed = YES;
}
- (void)device:(ICDevice *)device didEncounterError:(NSError *)error {
    self.error = error;
}
@end

static BOOL waitFor(BOOL (^condition)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:12];
    while (!condition() && deadline.timeIntervalSinceNow > 0) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
    return condition();
}

static BOOL checkFlatbed(ScannerBrowser *delegate) {
    ICScannerDevice *scanner = delegate.scanner;
    scanner.delegate = delegate;
    [scanner requestOpenSession];
    waitFor(^BOOL{
        return delegate.error || !delegate.scanner ||
            (delegate.opened && scanner.selectedFunctionalUnit.supportedResolutions.count > 0);
    });
    ICScannerFunctionalUnit *unit = scanner.selectedFunctionalUnit;
    BOOL ready = delegate.scanner && delegate.opened && !delegate.error &&
        unit.type == ICScannerFunctionalUnitTypeFlatbed && unit.supportedResolutions.count > 0;
    if (ready) {
        NSMutableArray<NSString *> *dpi = [NSMutableArray array];
        [unit.supportedResolutions enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
            (void)stop;
            NSString *value = range.length == 1 ? [@(range.location) stringValue] :
                [NSString stringWithFormat:@"%lu–%lu", (unsigned long)range.location,
                    (unsigned long)(NSMaxRange(range) - 1)];
            [dpi addObject:value];
        }];
        printf("Flatbed resolutions reported by Image Capture (dpi): %s\n",
               [dpi componentsJoinedByString:@", "].UTF8String);
    } else {
        fprintf(stderr, "Could not read flatbed controls: %s\n",
            delegate.error.localizedDescription.UTF8String ?: "scanner unavailable or timed out");
    }
    if (delegate.opened && delegate.scanner) {
        [scanner requestCloseSession];
        if (!waitFor(^BOOL{ return delegate.closed || !delegate.scanner; }) || delegate.error) {
            fprintf(stderr, "Image Capture did not confirm a clean session close.\n");
            ready = NO;
        }
    }
    scanner.delegate = nil;
    return ready;
}

int main(int argc, const char **argv) {
    BOOL details = NO, openOnly = NO;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--details")) details = YES;
        else if (!strcmp(argv[i], "--open")) openOnly = YES;
        else { fprintf(stderr, "Usage: check-scanner [--open] [--details]\n"); return 2; }
    }
    @autoreleasepool {
        // Keep the delegate alive throughout asynchronous browsing.
        ScannerBrowser *delegate __attribute__((objc_precise_lifetime)) = [ScannerBrowser new];
        delegate.openDriverOnly = openOnly;
        ICDeviceBrowser *browser = [ICDeviceBrowser new];
        browser.delegate = delegate;
        browser.browsedDeviceTypeMask = (ICDeviceTypeMask)(ICDeviceTypeMaskScanner |
            ICDeviceLocationTypeMaskLocal | ICDeviceLocationTypeMaskRemote);
        [browser start];
        waitFor(^BOOL{ return delegate.scanner != nil; });
        ICScannerDevice *scanner = delegate.scanner;
        BOOL success = scanner != nil;
        if (scanner) {
            printf("Image Capture found %s\n", scanner.name.UTF8String);
            if (scanner.transportType) printf("Transport: %s\n", scanner.transportType.UTF8String);
            if (scanner.modulePath) printf("Device module: %s\n", scanner.modulePath.UTF8String);
            if (details) success = checkFlatbed(delegate);
        } else {
            fprintf(stderr, "Image Capture did not report a DCP-T420W within 12 seconds.\n");
        }
        [browser stop];
        return success ? 0 : 1;
    }
}
