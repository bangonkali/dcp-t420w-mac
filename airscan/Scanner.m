// SPDX-License-Identifier: MIT
#import "Scanner.h"
#import <CommonCrypto/CommonDigest.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <sys/stat.h>

NSString *const ScannerName = @"Brother DCP-T420W (Open Scanner)";
NSString *const JobPath = @"/eSCL/ScanJobs";
static NSString *const nsScan = @"http://schemas.hp.com/imaging/escl/2011/05/03";
static NSString *const nsPWG = @"http://www.pwg.org/schemas/2010/12/sm";
// Units are 1/300 inch. The native device reports 10105 by 27874 at 1200x2400.
static const NSInteger bedWidth = 2526, bedHeight = 3484;
static NSArray *resolutions(void) { return @[ @100, @150, @200, @300, @400, @600, @1200 ]; }
static NSDictionary *modes(void) {
    return @{@"RGB24" : @"color", @"Grayscale8" : @"gray", @"BlackAndWhite1" : @"bw"};
}
static NSDictionary *formats(void) {
    return @{
        @"image/jpeg" : @"public.jpeg",
        @"image/png" : @"public.png",
        @"application/pdf" : @"com.adobe.pdf",
        @"image/tiff" : @"public.tiff"
    };
}
static NSData *xml(NSString *name, NSString *body) {
    return
        [[NSString stringWithFormat:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?><scan:%@ xmlns:scan=\"%@\" "
                                    @"xmlns:pwg=\"%@\"><pwg:Version>2.0</pwg:Version>%@</scan:%@>",
                                    name, nsScan, nsPWG, body, name] dataUsingEncoding:NSUTF8StringEncoding];
}
static NSString *value(NSXMLElement *node, NSString *ns, NSString *key) {
    NSArray *v = [node elementsForLocalName:key URI:ns];
    return v.count == 1 ? [v[0] stringValue] : nil;
}
static NSInteger number(NSString *s, NSInteger fallback) {
    if (!s)
        return fallback;
    if (!s.length || s.length > 6 ||
        [s rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location !=
            NSNotFound)
        return -1;
    return s.integerValue;
}

@interface ScanJob : NSObject
@property(copy) NSString *path, *format;
@property(strong) NSURL *directory, *result;
@property(strong) NSTask *task;
@property(strong) NSDate *finished;
@property BOOL failed, canceled;
@property NSInteger xdpi, ydpi;
@end
@implementation ScanJob
- (void)dealloc {
    if (_directory)
        [[NSFileManager defaultManager] removeItemAtURL:_directory error:nil];
}
@end

static BOOL convert(ScanJob *job, NSURL *tiff) {
    if ([job.format isEqual:@"image/tiff"]) {
        job.result = tiff;
        return YES;
    }
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)tiff, NULL);
    if (!source)
        return NO;
    NSURL *out = [job.directory URLByAppendingPathComponent:@"document"];
    BOOL ok = NO;
    if ([job.format isEqual:@"application/pdf"]) {
        CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
        if (image) {
            CGRect page = CGRectMake(0, 0, CGImageGetWidth(image) * 72.0 / job.xdpi,
                                     CGImageGetHeight(image) * 72.0 / job.ydpi);
            CGContextRef pdf = CGPDFContextCreateWithURL((__bridge CFURLRef)out, &page, NULL);
            if (pdf) {
                CGPDFContextBeginPage(pdf, NULL);
                CGContextDrawImage(pdf, page, image);
                CGPDFContextEndPage(pdf);
                CGPDFContextClose(pdf);
                CGContextRelease(pdf);
                ok = YES;
            }
            CGImageRelease(image);
        }
    } else {
        CGImageDestinationRef dest = CGImageDestinationCreateWithURL(
            (__bridge CFURLRef)out, (__bridge CFStringRef)formats()[job.format], 1, NULL);
        if (dest) {
            NSDictionary *props = @{
                (__bridge id)kCGImagePropertyDPIWidth : @(job.xdpi),
                (__bridge id)kCGImagePropertyDPIHeight : @(job.ydpi),
                (__bridge id)kCGImageDestinationLossyCompressionQuality : @0.95
            };
            CGImageDestinationAddImageFromSource(dest, source, 0, (__bridge CFDictionaryRef)props);
            ok = CGImageDestinationFinalize(dest);
            CFRelease(dest);
        }
    }
    CFRelease(source);
    if (ok)
        job.result = out;
    return ok;
}

@implementation OpenScanner {
    NSString *_host, *_helper, *_uuid;
    NSCondition *_lock;
    ScanJob *_active;
    BOOL _stopping;
}
@synthesize uuid = _uuid;
- (instancetype)initWithHost:(NSString *)host helper:(NSString *)helper {
    if ((self = [super init])) {
        _host = [host copy];
        _helper = [helper copy];
        _lock = [NSCondition new];
        NSData *key = [[@"org.dcp-t420w-open.airscan:" stringByAppendingString:host.lowercaseString]
            dataUsingEncoding:NSUTF8StringEncoding];
        unsigned char hash[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(key.bytes, (CC_LONG)key.length, hash);
        hash[6] = (hash[6] & 15) | 0x80;
        hash[8] = (hash[8] & 63) | 0x80;
        _uuid = [[NSUUID alloc] initWithUUIDBytes:hash].UUIDString;
    }
    return self;
}
- (NSData *)capabilities {
    NSMutableString *dpi = [NSMutableString string];
    for (NSNumber *x in resolutions()) {
        [dpi appendFormat:
                 @"<scan:DiscreteResolution><scan:XResolution>%@</scan:XResolution><scan:YResolution>%@</"
                 @"scan:YResolution></scan:DiscreteResolution>",
                 x, x];
    }
    for (NSNumber *x in @[@600, @1200]) {
        [dpi appendFormat:@"<scan:DiscreteResolution><scan:XResolution>%@</scan:XResolution>"
                           "<scan:YResolution>%ld</scan:YResolution></scan:DiscreteResolution>", x, 2 * x.integerValue];
    }
    NSMutableString *mime = [NSMutableString string];
    for (NSString *f in @[ @"image/jpeg", @"image/png", @"image/tiff", @"application/pdf" ]) {
        [mime appendFormat:@"<pwg:DocumentFormat>%@</pwg:DocumentFormat><scan:DocumentFormatExt>%@</"
                           @"scan:DocumentFormatExt>",
                           f, f];
    }
    static const unsigned char template[] = {
#include "build/capabilities.inc"
    };
    NSMutableString *profile = [[[NSString alloc] initWithBytes:template length:sizeof(template)
                                                      encoding:NSUTF8StringEncoding] mutableCopy];
    NSDictionary *values = @{@"{uuid}": _uuid, @"{width}": @(bedWidth).stringValue,
                             @"{height}": @(bedHeight).stringValue, @"{formats}":mime, @"{resolutions}":dpi};
    for (NSString *key in values)
        [profile replaceOccurrencesOfString:key withString:values[key] options:0 range:NSMakeRange(0, profile.length)];
    return [profile dataUsingEncoding:NSUTF8StringEncoding];
}
- (void)expireLocked {
    if (_active.finished && [_active.finished timeIntervalSinceNow] < -120)
        _active = nil;
}
- (NSData *)status {
    [_lock lock];
    [self expireLocked];
    ScanJob *j = _active;
    NSString *info =
        j ? [NSString stringWithFormat:
                          @"<scan:JobInfo><pwg:JobUri>%@</pwg:JobUri><pwg:JobState>%@</"
                          @"pwg:JobState><scan:ImagesToTransfer>%d</scan:ImagesToTransfer></scan:JobInfo>",
                          j.path, j.failed ? @"Aborted" : @"Processing", j.finished && !j.failed]
          : @"";
    NSString *body = [NSString stringWithFormat:@"<pwg:State>%@</pwg:State><scan:Jobs>%@</scan:Jobs>",
                                                j && !j.finished ? @"Processing" : @"Idle", info];
    [_lock unlock];
    return xml(@"ScannerStatus", body);
}
- (NSInteger)createJob:(NSData *)ticket location:(NSString **)location {
    NSString *raw = [[NSString alloc] initWithData:ticket encoding:NSUTF8StringEncoding];
    if (!raw || [raw rangeOfString:@"<!DOCTYPE" options:NSCaseInsensitiveSearch].location != NSNotFound)
        return 400;
    NSXMLDocument *doc = [[NSXMLDocument alloc] initWithData:ticket
                                                     options:NSXMLNodeLoadExternalEntitiesNever
                                                       error:nil];
    NSXMLElement *node = doc.rootElement;
    if (![node.localName isEqual:@"ScanSettings"] || ![node.URI isEqual:nsScan])
        return 400;
    NSString *source = value(node, nsPWG, @"InputSource") ?: value(node, nsScan, @"InputSource") ?: @"Platen";
    NSString *mode = modes()[value(node, nsScan, @"ColorMode") ?: @"RGB24"];
    NSString *format = value(node, nsScan, @"DocumentFormatExt") ?: value(node, nsPWG, @"DocumentFormat") ?: @"image/jpeg";
    NSInteger xdpi = number(value(node, nsScan, @"XResolution"), 300),
              ydpi = number(value(node, nsScan, @"YResolution"), xdpi);
    if (![source isEqual:@"Platen"] || !mode || !formats()[format] ||
        ![resolutions() containsObject:@(xdpi)] || !(xdpi == ydpi || ((xdpi == 600 || xdpi == 1200) && ydpi == 2*xdpi)))
        return 400;
    NSArray *regions =
        [[node elementsForLocalName:@"ScanRegions" URI:nsPWG].firstObject elementsForLocalName:@"ScanRegion"
                                                                                           URI:nsPWG];
    if (regions.count > 1)
        return 400;
    NSXMLElement *r = regions.firstObject;
    NSString *units = value(r, nsPWG, @"ContentRegionUnits") ?: value(r, nsScan, @"ContentRegionUnits");
    if (units && ![units isEqual:@"escl:ThreeHundredthsOfInches"] &&
        ![units hasSuffix:@":ThreeHundredthsOfInches"] && ![units isEqual:@"ThreeHundredthsOfInches"])
        return 400;
    NSInteger x = number(value(r, nsPWG, @"XOffset"), 0), y = number(value(r, nsPWG, @"YOffset"), 0);
    NSInteger w = number(value(r, nsPWG, @"Width"), bedWidth - x),
              h = number(value(r, nsPWG, @"Height"), bedHeight - y);
    if (x < 0 || y < 0 || w < 1 || h < 1 || x + w > bedWidth || y + h > bedHeight)
        return 400;
    // Convert inclusive origin and exclusive end independently. At a few
    // resolutions the device rounds its physical bed down to a whole pixel.
    NSInteger pixelsWide = bedWidth * xdpi / 300, pixelsHigh = bedHeight * ydpi / 300;
    NSInteger x0 = MIN(x * xdpi / 300, pixelsWide - 1), y0 = MIN(y * ydpi / 300, pixelsHigh - 1);
    NSInteger x1 = MIN(((x + w) * xdpi + 299) / 300, pixelsWide);
    NSInteger y1 = MIN(((y + h) * ydpi + 299) / 300, pixelsHigh);
    [_lock lock];
    [self expireLocked];
    if (_active || _stopping) {
        [_lock unlock];
        return 503;
    }
    ScanJob *job = [ScanJob new];
    job.path = [JobPath stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    job.format = format;
    job.xdpi = xdpi;
    job.ydpi = ydpi;
    job.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()
                                isDirectory:YES] URLByAppendingPathComponent:job.path.lastPathComponent
                                                                 isDirectory:YES];
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtURL:job.directory
                                  withIntermediateDirectories:NO
                                                   attributes:@{NSFilePosixPermissions : @0700}
                                                        error:&error]) {
        [_lock unlock];
        return 500;
    }
    NSURL *tiff = [job.directory URLByAppendingPathComponent:@"scan.tiff"];
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:_helper];
    task.arguments = @[
        _host, [NSString stringWithFormat:@"%ldx%ld", (long)xdpi, (long)ydpi], mode, tiff.path,
        @(x0).stringValue, @(y0).stringValue, @(x1 - x0).stringValue, @(y1 - y0).stringValue
    ];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    // Requests run on GCD workers. Observe child termination independently of
    // the launching thread's run loop, including when a client cancels a job.
    __weak ScanJob *weakJob = job;
    task.terminationHandler = ^(NSTask *finishedTask) {
        ScanJob *finished = weakJob;
        if (!finished)
            return;
        BOOL ok = finishedTask.terminationStatus == 0 && convert(finished, tiff);
        [self->_lock lock];
        finished.task = nil;
        finished.failed = !ok;
        finished.finished = [NSDate date];
        if (finished.canceled && self->_active == finished)
            self->_active = nil;
        [self->_lock broadcast];
        [self->_lock unlock];
        // A client can close without ever asking for its image.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 121 * NSEC_PER_SEC),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                         [self->_lock lock];
                         [self expireLocked];
                         [self->_lock unlock];
                       });
    };
    if (![task launchAndReturnError:&error]) {
        [_lock unlock];
        return 500;
    }
    job.task = task;
    _active = job;
    *location = job.path;
    [_lock unlock];
    return 201;
}
- (NSInteger)cancelJob:(NSString *)path {
    [_lock lock];
    ScanJob *j = _active;
    if (![j.path isEqual:path]) {
        [_lock unlock];
        return 404;
    }
    j.canceled = YES;
    if (j.task.running)
        [j.task terminate];
    if (j.finished)
        _active = nil;
    [_lock broadcast];
    [_lock unlock];
    return 200;
}
- (void)stop {
    [_lock lock];
    _stopping = YES;
    ScanJob *job = _active;
    job.canceled = YES;
    if (job.task.running)
        [job.task terminate];
    [_lock broadcast];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:4];
    while (job && !job.finished && [_lock waitUntilDate:deadline]) {}
    if (job.directory)
        [NSFileManager.defaultManager removeItemAtURL:job.directory error:nil];
    [_lock unlock];
}
- (NSInteger)document:(NSString *)path file:(NSFileHandle **)file format:(NSString **)format {
    [_lock lock];
    ScanJob *j = _active;
    if (![j.path isEqual:path]) {
        [_lock unlock];
        return 404;
    }
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:300];
    while (!j.finished && !j.canceled && [_lock waitUntilDate:limit]) {
    }
    NSInteger status = 503;
    if (j == _active && j.finished && !j.canceled) {
        if (!j.failed) {
            *file = [NSFileHandle fileHandleForReadingFromURL:j.result error:nil];
            *format = j.format;
        }
        status = *file ? 200 : 503;
        _active = nil; // The open descriptor keeps the one-use image accessible until sent.
    }
    [_lock unlock];
    return status;
}
@end
