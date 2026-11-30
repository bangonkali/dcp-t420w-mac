// SPDX-License-Identifier: MIT
// Invoked by airscan/check.py --image-capture with its synthetic scanner's UUID.
#import <Foundation/Foundation.h>
#import <ImageCaptureCore/ImageCaptureCore.h>

@interface Probe : NSObject <ICDeviceBrowserDelegate, ICScannerDeviceDelegate>
@property(copy) NSString *targetUUID;
@property(strong) ICScannerDevice *scanner;
@property(strong) NSError *error;
@property BOOL opened, closed, completed, invalidBand;
@property NSUInteger rows;
@end

@implementation Probe
- (void)deviceBrowser:(ICDeviceBrowser *)browser didAddDevice:(ICDevice *)device moreComing:(BOOL)more {
    if ([device isKindOfClass:ICScannerDevice.class] && device.UUIDString.length &&
        [device.UUIDString caseInsensitiveCompare:self.targetUUID] == NSOrderedSame)
        self.scanner = (ICScannerDevice *)device;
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
- (void)scannerDevice:(ICScannerDevice *)scanner didCompleteScanWithError:(NSError *)error {
    if (error) self.error = error;
    self.completed = YES;
}
- (void)scannerDevice:(ICScannerDevice *)scanner didScanToBandData:(ICScannerBandData *)band {
    if (band.fullImageWidth != 99 || band.fullImageHeight != 99 || band.bitsPerPixel != 8 ||
        band.dataStartRow != self.rows || !band.dataBuffer.length)
        self.invalidBand = YES;
    self.rows += band.dataNumRows;
}
@end

static void waitFor(BOOL (^condition)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:30];
    while (!condition() && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) return 2;
        Probe *probe = [Probe new];
        probe.targetUUID = [[NSUUID alloc] initWithUUIDString:@(argv[1])].UUIDString;
        if (!probe.targetUUID) return 2;
        ICDeviceBrowser *browser = [ICDeviceBrowser new];
        browser.delegate = probe;
        browser.browsedDeviceTypeMask = (ICDeviceTypeMask)(ICDeviceTypeMaskScanner |
            ICDeviceLocationTypeMaskLocal | ICDeviceLocationTypeMaskRemote);
        [browser start];
        waitFor(^BOOL{ return probe.scanner != nil; });
        if (!probe.scanner) {
            fprintf(stderr, "Image Capture could not find the synthetic scanner.\n");
            [browser stop];
            return 1;
        }
        probe.scanner.delegate = probe;
        [probe.scanner requestOpenSession];
        waitFor(^BOOL{
            return probe.error || (probe.opened && probe.scanner.selectedFunctionalUnit.supportedResolutions.count);
        });
        ICScannerFunctionalUnit *unit = probe.scanner.selectedFunctionalUnit;
        BOOL ok = probe.opened && !probe.error && [unit.supportedResolutions containsIndex:1200] &&
            unit.nativeXResolution == 1200 && unit.nativeYResolution == 2400;
        if (ok) {
            probe.scanner.transferMode = ICScannerTransferModeMemoryBased;
            probe.scanner.maxMemoryBandSize = 256 * 1024;
            unit.measurementUnit = ICScannerMeasurementUnitInches;
            unit.resolution = 300;
            unit.pixelDataType = ICScannerPixelDataTypeGray;
            unit.bitDepth = 8;
            unit.scanArea = CGRectMake(.1, .1, .33, .33);
            [probe.scanner requestScan];
            waitFor(^BOOL{ return probe.error || probe.completed; });
            ok = probe.completed && !probe.invalidBand && probe.rows == 99 && !probe.error;
        }
        if (probe.opened) {
            [probe.scanner requestCloseSession];
            waitFor(^BOOL{ return probe.closed; });
            ok = ok && probe.closed && !probe.error;
        }
        [browser stop];
        if (!ok) {
            fprintf(stderr, "Image Capture fixture failed (opened %d, native %lu x %lu, completed %d, "
                    "rows %lu, invalid band %d, closed %d, %s).\n",
                    probe.opened, (unsigned long)unit.nativeXResolution, (unsigned long)unit.nativeYResolution,
                    probe.completed, (unsigned long)probe.rows, probe.invalidBand, probe.closed,
                    probe.error.localizedDescription.UTF8String ?: "no scanner error");
            return 1;
        }
        puts("Apple Image Capture transferred a 99 x 99 grayscale crop from the simulated scanner.");
        return 0;
    }
}
