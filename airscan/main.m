// SPDX-License-Identifier: MIT
#import "Scanner.h"
#import <arpa/inet.h>
#import <cups/http.h>
#import <dns_sd.h>
#import <signal.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <unistd.h>

static void serve(http_t *http, OpenScanner *scanner, uint16_t port) {
    httpSetTimeout(http, 15.0, NULL, NULL);
    char resource[1024];
    http_state_t method = httpReadRequest(http, resource, sizeof(resource));
    if (method == HTTP_STATE_ERROR || method == HTTP_STATE_WAITING)
        return;
    http_status_t headers;
    do {
        headers = httpUpdate(http);
    } while (headers == HTTP_STATUS_CONTINUE);
    if (headers != HTTP_STATUS_OK)
        return;

    NSInteger status = 404;
    NSString *path = [NSString stringWithUTF8String:resource];
    NSString *origin = [NSString stringWithFormat:@"http://localhost:%u", port];
    NSString *host = [NSString stringWithUTF8String:httpGetField(http, HTTP_FIELD_HOST)];
    NSString *location = nil, *type = nil;
    NSData *data = nil;
    NSFileHandle *file = nil;
    // Bind and advertise only on this computer. A web page must not be able
    // to start a job via DNS rebinding or a cross-origin simple/form POST.
    NSArray *hosts = @[
        @"localhost", @"localhost.", @"127.0.0.1", [NSString stringWithFormat:@"localhost:%u", port],
        [NSString stringWithFormat:@"localhost.:%u", port],
        [NSString stringWithFormat:@"127.0.0.1:%u", port]
    ];
    if (![hosts containsObject:host.lowercaseString])
        status = 403;
    else if (method == HTTP_STATE_GET && [path isEqual:@"/eSCL/ScannerCapabilities"]) {
        data = scanner.capabilities;
        type = @"text/xml";
        status = 200;
    } else if (method == HTTP_STATE_GET && [path isEqual:@"/eSCL/ScannerStatus"]) {
        data = scanner.status;
        type = @"text/xml";
        status = 200;
    } else if (method == HTTP_STATE_POST && [path isEqual:JobPath]) {
        NSString *contentType = [NSString stringWithUTF8String:httpGetField(http, HTTP_FIELD_CONTENT_TYPE)];
        NSString *mime = [[contentType componentsSeparatedByString:@";"].firstObject.lowercaseString
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (![@[ @"text/xml", @"application/xml" ] containsObject:mime])
            status = 415;
        else {
            if (httpGetExpect(http) == HTTP_STATUS_CONTINUE)
                httpWriteResponse(http, HTTP_STATUS_CONTINUE);
            NSMutableData *body = [NSMutableData data];
            char chunk[4096];
            ssize_t n = 0;
            while (body.length <= 65536 && (n = httpRead2(http, chunk, sizeof(chunk))) > 0)
                [body appendBytes:chunk length:(size_t)n];
            status = body.length > 65536 ? 413 : n < 0 ? 400 : [scanner createJob:body location:&location];
        }
    } else if ([path hasPrefix:[JobPath stringByAppendingString:@"/"]]) {
        if (method == HTTP_STATE_DELETE)
            status = [scanner cancelJob:path];
        else if (method == HTTP_STATE_GET && [path.lastPathComponent isEqual:@"NextDocument"])
            status = [scanner document:path.stringByDeletingLastPathComponent file:&file format:&type];
    }
    httpClearFields(http);
    httpSetKeepAlive(http, HTTP_KEEPALIVE_OFF);
    httpSetField(http, HTTP_FIELD_CONNECTION, "close");
    if (location)
        httpSetField(http, HTTP_FIELD_LOCATION, [origin stringByAppendingString:location].UTF8String);
    if (type)
        httpSetField(http, HTTP_FIELD_CONTENT_TYPE, type.UTF8String);
    unsigned long long length = data.length;
    if (file) {
        struct stat st;
        if (fstat(file.fileDescriptor, &st) == 0)
            length = st.st_size;
    }
    if (length)
        httpSetLength(http, (size_t)length);
    else
        httpSetField(http, HTTP_FIELD_CONTENT_LENGTH, "0");
    if (httpWriteResponse(http, (http_status_t)status) == HTTP_STATE_ERROR)
        return;
    if (data.length)
        httpWrite2(http, data.bytes, data.length);
    if (file) {
        char chunk[65536];
        ssize_t n;
        while ((n = read(file.fileDescriptor, chunk, sizeof(chunk))) > 0 &&
               httpWrite2(http, chunk, (size_t)n) == n) {
        }
        [file closeFile];
    }
    httpFlushWrite(http);
}

// A loopback DNS-SD registration is visible to Image Capture on this Mac.
static void publishResult(DNSServiceRef ref, DNSServiceFlags flags, DNSServiceErrorType error,
                          const char *name, const char *type, const char *domain, void *ctx) {
    if (error) {
        fprintf(stderr, "Could not publish local AirScan scanner (%d).\n", error);
        exit(1);
    }
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "Usage: dcp-airscan PRINTER-HOST\n");
            return 2;
        }
        NSString *host = [NSString stringWithUTF8String:argv[1]];
        NSString *dir = NSProcessInfo.processInfo.arguments.firstObject.stringByStandardizingPath
                            .stringByDeletingLastPathComponent;
        NSString *helper = [dir stringByAppendingPathComponent:@"dcp-scan"];
        if (![helper isAbsolutePath])
            helper =
                [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:helper];
        if (!host.length || ![NSFileManager.defaultManager isExecutableFileAtPath:helper]) {
            fprintf(stderr, "Specify a printer host and install dcp-scan beside this program.\n");
            return 2;
        }
        signal(SIGPIPE, SIG_IGN);
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        struct sockaddr_in addr = {
            .sin_len = sizeof(addr), .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
        if (fd < 0 || bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(fd, 10) < 0) {
            perror("Local scanner listener");
            return 1;
        }
        socklen_t size = sizeof(addr);
        if (getsockname(fd, (struct sockaddr *)&addr, &size) < 0)
            return 1;
        uint16_t port = ntohs(addr.sin_port);
        OpenScanner *scanner = [[OpenScanner alloc] initWithHost:host helper:helper];
        // launchd sends SIGTERM on logout, reconfiguration and removal.
        signal(SIGTERM, SIG_IGN);
        dispatch_source_t __attribute__((objc_precise_lifetime)) termination =
            dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0));
        dispatch_source_set_event_handler(termination, ^{ [scanner stop]; exit(0); });
        dispatch_resume(termination);
        TXTRecordRef txt;
        TXTRecordCreate(&txt, 0, NULL);
        NSDictionary *fields = @{
            @"txtvers" : @"1",
            @"vers" : @"2.0",
            @"ty" : ScannerName,
            @"rs" : @"eSCL",
            @"is" : @"platen",
            @"cs" : @"binary,grayscale,color",
            @"pdl" : @"image/jpeg,image/png,image/tiff,application/pdf",
            @"duplex" : @"F",
            @"UUID" : scanner.uuid
        };
        for (NSString *key in fields) {
            NSData *v = [fields[key] dataUsingEncoding:NSUTF8StringEncoding];
            TXTRecordSetValue(&txt, key.UTF8String, (uint8_t)v.length, v.bytes);
        }
        DNSServiceRef ref = NULL;
        DNSServiceErrorType err =
            DNSServiceRegister(&ref, 0, kDNSServiceInterfaceIndexLocalOnly, ScannerName.UTF8String,
                               "_uscan._tcp", "local.", "localhost.", addr.sin_port, TXTRecordGetLength(&txt),
                               TXTRecordGetBytesPtr(&txt), publishResult, NULL);
        TXTRecordDeallocate(&txt);
        if (err || DNSServiceSetDispatchQueue(ref, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0))) {
            fprintf(stderr, "Local Bonjour publication failed (%d).\n", err);
            return 1;
        }
        printf("Listening http://localhost:%u/eSCL/\n", port);
        fflush(stdout);
        dispatch_semaphore_t slots = dispatch_semaphore_create(12);
        while (1) {
            dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
            http_t *http = httpAcceptConnection(fd, 1);
            if (!http) {
                dispatch_semaphore_signal(slots);
                if (errno == EINTR)
                    continue;
                perror("accept");
                return 1;
            }
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
              @autoreleasepool {
                  serve(http, scanner, port);
                  httpClose(http);
                  dispatch_semaphore_signal(slots);
              }
            });
        }
    }
}
