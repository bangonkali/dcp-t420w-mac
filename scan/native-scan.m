// SPDX-License-Identifier: MIT
// Acquire a flatbed region from the Brother DCP-T420W over TCP 54921.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <netdb.h>
#include <poll.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <unistd.h>

typedef struct { int xdpi, ydpi, x, y, width, height; } ScanArea;

static BOOL fail(const char *message) {
    fprintf(stderr, "%s\n", message);
    return NO;
}

static BOOL readBytes(int fd, void *bytes, size_t count) {
    uint8_t *out = bytes;
    while (count) {
        ssize_t n = recv(fd, out, count, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return fail("The scanner disconnected or timed out during a response.");
        out += n;
        count -= (size_t)n;
    }
    return YES;
}

static BOOL sendCommand(int fd, NSString *command) {
    NSMutableData *packet = [NSMutableData dataWithBytes:"\x1b" length:1];
    [packet appendData:[command dataUsingEncoding:NSASCIIStringEncoding]];
    [packet appendBytes:"\x80" length:1];
    const uint8_t *bytes = packet.bytes;
    size_t length = packet.length;
    while (length) {
        ssize_t n = send(fd, bytes, length, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return fail("Could not send the scan request.");
        bytes += n;
        length -= (size_t)n;
    }
    return YES;
}

static int dial(const char *host) {
    struct addrinfo hints = {.ai_family = AF_UNSPEC, .ai_socktype = SOCK_STREAM};
    struct addrinfo *list = NULL;
    if (getaddrinfo(host, "54921", &hints, &list)) return -1;
    int fd = -1;
    for (const struct addrinfo *a = list; a; a = a->ai_next) {
        fd = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
        if (fd < 0) continue;
        int flags = fcntl(fd, F_GETFL);
        BOOL ok = flags != -1 && fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0;
        if (ok && connect(fd, a->ai_addr, a->ai_addrlen) < 0) {
            struct pollfd pfd = {.fd = fd, .events = POLLOUT};
            int error = 0;
            socklen_t length = sizeof error;
            ok = errno == EINPROGRESS && poll(&pfd, 1, 5000) > 0 &&
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && !error;
        }
        if (ok && fcntl(fd, F_SETFL, flags) == 0) break;
        close(fd);
        fd = -1;
    }
    freeaddrinfo(list);
    return fd;
}

static int openScanner(const char *host) {
    for (int attempt = 0; attempt < 7; attempt++) {
        int fd = dial(host);
        if (fd < 0) { fail("Could not connect to the Brother scanner on TCP port 54921."); return -1; }
        struct timeval timeout = {.tv_sec = 60};
        int yes = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout);
        char greeting[9];
        if (!readBytes(fd, greeting, sizeof greeting)) { close(fd); return -1; }
        if (!memcmp(greeting, "+OK 200\r\n", sizeof greeting)) return fd;
        close(fd);
        if (memcmp(greeting, "-NG 401\r\n", sizeof greeting)) break;
        if (attempt < 6) sleep(1);
    }
    fail("The scanner is busy or declined the connection.");
    return -1;
}

static BOOL negotiate(int fd, ScanArea *area) {
    NSString *query = [NSString stringWithFormat:@"I\nD=SIN\nM=CGRAY\nR=%d,%d\n", area->xdpi, area->ydpi];
    unsigned char head[3];
    if (!sendCommand(fd, query) || !readBytes(fd, head, sizeof head)) return NO;
    if (head[0]) {
        fprintf(stderr, "Scanner declined the flatbed query (status 0x%02x). Check the device and try again.\n", head[0]);
        return NO;
    }
    unsigned length = head[1] | (head[2] << 8);
    char body[128] = {0};
    if (!length || length >= sizeof body || !readBytes(fd, body, length))
        return fail("Invalid scanner dimensions response.");
    // This unit returns seven comma-separated unsigned fields and a trailing comma.
    int columns[7] = {0};
    char *p = body;
    for (int i = 0; i < 7; i++) {
        char *end;
        errno = 0;
        long n = strtol(p, &end, 10);
        if (*p < '0' || *p > '9' || errno || n > INT_MAX || *end != ',')
            return fail("Invalid dimensions reported by the scanner.");
        columns[i] = (int)n;
        p = end + 1;
    }
    if (*p || columns[2] != 2 || columns[0] != area->xdpi || columns[1] != area->ydpi)
        return fail("The scanner did not accept the requested flatbed resolution.");
    area->width = columns[4];
    area->height = columns[6];
    if (area->width < 1 || area->width > 11000 || area->height < 1 || area->height > 29000)
        return fail("Invalid flatbed pixel dimensions.");
    return YES;
}

static BOOL receiveJPEG(int fd, ScanArea region, FILE *file) {
    NSString *request = [NSString stringWithFormat:
        @"X\nA=%d,%d,%d,%d\nB=50\nC=JPEG\nD=SIN\nG=1\nL=128\nM=CGRAY\nN=50\nR=%d,%d\nS=NORMAL_SCAN\nP=0\n",
        region.x, region.y, region.x + region.width, region.y + region.height,
        region.xdpi, region.ydpi];
    if (!sendCommand(fd, request)) return NO;
    uint8_t chunk[65536];
    size_t received = 0;
    BOOL pageEnd = NO;
    for (;;) {
        uint8_t id;
        if (!readBytes(fd, &id, 1)) return NO;
        if (id == 0x80) break;
        uint8_t header[9];
        if (!readBytes(fd, header, sizeof header)) return NO;
        if (pageEnd || header[0] != 7 || header[1] != 0 || header[2] != 1 || header[3] != 0)
            return fail("Unexpected scan page header.");
        if (id == 0x82) { pageEnd = YES; continue; }
        if (id != 0x64) return fail("The scanner did not return JPEG image records.");
        uint8_t len[2];
        if (!readBytes(fd, len, sizeof len)) return NO;
        size_t n = len[0] | (len[1] << 8);
        if (n > (size_t)region.width * region.height * 4 + 1048576 - received)
            return fail("Too much data for the requested scan region.");
        if (!readBytes(fd, chunk, n) || fwrite(chunk, 1, n, file) != n)
            return fail("Could not receive or spool the image.");
        received += n;
    }
    return (pageEnd && received && fflush(file) == 0) || fail("The scanner returned an incomplete page.");
}

static CGImageRef converted(CGImageRef input, NSString *mode) {
    if ([mode isEqualToString:@"color"]) return CGImageRetain(input);
    size_t w = CGImageGetWidth(input), h = CGImageGetHeight(input);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceGray();
    CGContextRef gray = CGBitmapContextCreate(NULL, w, h, 8, w, space, (CGBitmapInfo)kCGImageAlphaNone);
    CGImageRef result = NULL;
    if (gray) {
        CGContextDrawImage(gray, CGRectMake(0, 0, w, h), input);
        if ([mode isEqualToString:@"gray"]) result = CGBitmapContextCreateImage(gray);
        else {
            size_t stride = (w + 7) / 8;
            NSMutableData *packed = [NSMutableData dataWithLength:stride * h];
            const uint8_t *samples = CGBitmapContextGetData(gray);
            uint8_t *bits = packed.mutableBytes;
            for (size_t y = 0; y < h; y++) {
                for (size_t x = 0; x < w; x++)
                    if (samples[y*w+x] >= 128) bits[y*stride+x/8] |= 0x80 >> (x%8);
            }
            CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)packed);
            if (provider) {
                result = CGImageCreate(w, h, 1, 1, stride, space, (CGBitmapInfo)kCGImageAlphaNone,
                    provider, NULL, false, kCGRenderingIntentDefault);
                CGDataProviderRelease(provider);
            }
        }
        CGContextRelease(gray);
    }
    CGColorSpaceRelease(space);
    return result;
}

static BOOL saveTIFF(FILE *file, NSURL *url, NSString *mode, ScanArea region, ScanArea wire) {
    off_t length = ftello(file);
    if (length <= 0) return fail("Empty scanner image.");
    void *memory = mmap(NULL, (size_t)length, PROT_READ, MAP_PRIVATE, fileno(file), 0);
    if (memory == MAP_FAILED) return fail("Could not map temporary image.");
    CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, memory, length, kCFAllocatorNull);
    CGImageSourceRef source = data ? CGImageSourceCreateWithData(data, NULL) : NULL;
    NSDictionary *meta = source ? CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL)) : nil;
    size_t w = [meta[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    size_t h = [meta[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    // The JPEG encoder pads its final horizontal block to 16 pixels.
    // A full-width scan can end between blocks even when its start is aligned.
    BOOL geometryOK = w >= (size_t)wire.width && w <= (size_t)((wire.width + 15) & ~15) &&
        h == (size_t)wire.height;
    CGImageRef page = source && geometryOK && CGImageSourceGetStatus(source) == kCGImageStatusComplete
        ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    CGImageRef crop = page ? CGImageCreateWithImageInRect(page, CGRectMake(region.x - wire.x,
        region.y - wire.y, region.width, region.height)) : NULL;
    CGImageRef image = crop ? converted(crop, mode) : NULL;
    CGImageDestinationRef destination = image ? CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
        CFSTR("public.tiff"), 1, NULL) : NULL;
    BOOL ok = NO;
    if (destination) {
        NSDictionary *options = @{
            (__bridge NSString *)kCGImagePropertyDPIWidth: @(region.xdpi),
            (__bridge NSString *)kCGImagePropertyDPIHeight: @(region.ydpi),
            (__bridge NSString *)kCGImagePropertyTIFFDictionary: @{
                (__bridge NSString *)kCGImagePropertyTIFFCompression: [mode isEqualToString:@"bw"] ? @4 : @5
            }
        };
        CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)options);
        ok = CGImageDestinationFinalize(destination);
        CFRelease(destination);
    }
    CGImageRelease(image);
    CGImageRelease(crop);
    CGImageRelease(page);
    if (source) CFRelease(source);
    if (data) CFRelease(data);
    munmap(memory, (size_t)length);
    if (!geometryOK) fprintf(stderr, "Requested %d x %d pixels, scanner returned %zu x %zu.\n", wire.width, wire.height, w, h);
    return ok || fail("Could not decode the scanned image or produce the TIFF.");
}

static BOOL number(const char *s, int *value) {
    char *end;
    errno = 0;
    long n = strtol(s, &end, 10);
    if (*s < '0' || *s > '9' || *end || errno || n > INT_MAX) return NO;
    *value = (int)n;
    return YES;
}

static int usage(void) {
    fprintf(stderr, "Usage: dcp-scan HOST XDPIxYDPI info\n"
        "       dcp-scan HOST XDPIxYDPI color|gray|bw OUTPUT.tiff [X Y WIDTH HEIGHT]\n");
    return 2;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 4 && argc != 5 && argc != 9) return usage();
        ScanArea area = {0};
        NSString *dpi = [NSString stringWithUTF8String:argv[2]];
        NSArray<NSString *> *parts = [dpi componentsSeparatedByString:@"x"];
        if (parts.count != 2 || !number(parts[0].UTF8String, &area.xdpi) || !number(parts[1].UTF8String, &area.ydpi) ||
            area.xdpi < 1 || area.xdpi > 1200 || area.ydpi < 1 || area.ydpi > 2400) return usage();
        NSString *mode = [NSString stringWithUTF8String:argv[3]];
        BOOL info = [mode isEqualToString:@"info"];
        if (info ? argc != 4 : (argc < 5 || ![@[@"color",@"gray",@"bw"] containsObject:mode])) return usage();
        if (!info && access(argv[4], F_OK) == 0) {
            fail("Choose a new TIFF filename; this path exists.");
            return 1;
        }
        int fd = openScanner(argv[1]);
        if (fd < 0) return 1;
        BOOL ok = negotiate(fd, &area);
        if (ok && info) printf("%d %d\n", area.width, area.height);
        if (ok && !info) {
            ScanArea region = area;
            if (argc == 9 && (!number(argv[5], &region.x) || !number(argv[6], &region.y) ||
                !number(argv[7], &region.width) || !number(argv[8], &region.height) ||
                region.width < 1 || region.height < 1 || region.x > area.width - region.width ||
                region.y > area.height - region.height)) ok = fail("Scan rectangle lies outside the flatbed.");
            ScanArea wire = region;
            if (ok) {
                // Anchor blocks in platen coordinates so that an arbitrary
                // user crop starts at the same point at every resolution.
                wire.x = region.x & ~15;
                int right = MIN(area.width, (region.x + region.width + 15) & ~15);
                wire.width = right - wire.x;
            }
            FILE *file = ok ? tmpfile() : NULL;
            if (ok && !file) ok = fail("Could not create a private temporary image spool.");
            if (ok) ok = receiveJPEG(fd, wire, file);
            close(fd);
            fd = -1;
            if (ok) {
                NSString *path = [NSFileManager.defaultManager stringWithFileSystemRepresentation:argv[4] length:strlen(argv[4])];
                NSURL *url = [NSURL fileURLWithPath:path];
                NSString *temp = [url.URLByDeletingLastPathComponent.path stringByAppendingPathComponent:@".dcp-scan.XXXXXXXX"];
                char *name = strdup(temp.fileSystemRepresentation);
                int tempfd = name ? mkstemp(name) : -1;
                if (tempfd < 0) ok = fail("Could not create a TIFF in the output directory.");
                else {
                    close(tempfd);
                    NSURL *out = [NSURL fileURLWithFileSystemRepresentation:name isDirectory:NO relativeToURL:nil];
                    ok = saveTIFF(file, out, mode, region, wire);
                    if (ok && link(name, argv[4]) != 0) ok = fail("Could not publish the TIFF without overwriting an existing file.");
                    unlink(name);
                }
                free(name);
            }
            if (file) fclose(file);
        }
        if (fd >= 0) close(fd);
        return ok ? 0 : 1;
    }
}
