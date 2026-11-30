// SPDX-License-Identifier: MIT
// Foreground Brother scan-to-PC target. The scanner sends button events
// to the UDP listener and the sibling dcp-scan helper acquires the flatbed.
#import <Foundation/Foundation.h>
#import <Vision/Vision.h>
#import <arpa/inet.h>
#import <curl/curl.h>
#import <errno.h>
#import <mach-o/dyld.h>
#import <netdb.h>
#import <poll.h>
#import <readpassphrase.h>
#import <signal.h>
#import <spawn.h>
#import <sys/stat.h>
#import <sys/wait.h>
#import <unistd.h>

extern char **environ;
static const char *scanKeyOID = "1.3.6.1.4.1.2435.2.3.9.2.11.1.1.0";
static volatile sig_atomic_t stopping;

static NSDictionary<NSString *, NSNumber *> *applicationNumbers(void) {
    return @{@"IMAGE": @1, @"EMAIL": @2, @"OCR": @3, @"FILE": @5};
}

static void stopListener(int sig) {
    (void)sig;
    stopping = 1;
}

static size_t appendResponse(char *bytes, size_t size, size_t n, void *context) {
    NSMutableData *data = (__bridge NSMutableData *)context;
    size_t length = size * n;
    if (length > 128 * 1024 - data.length) return 0;
    [data appendBytes:bytes length:length];
    return length;
}

// The one write is a short-lived destination advertisement. No persistent
// button assignment or scanner settings are changed by this program.
static BOOL registerTarget(CURL *client, NSString *name, NSString *localIP, NSString *function) {
    NSString *value = [NSString stringWithFormat:
        @"TYPE=BR;BUTTON=SCAN;DURATION=360;CC=1;HOST=%@:54925;USER=\"%@\";FUNC=%@;APPNUM=%@;",
        localIP, name, function, applicationNumbers()[function]];
    NSString *oid = @(scanKeyOID);
    NSData *body = [NSJSONSerialization dataWithJSONObject:
        @{@"request": @[@{@"key": oid, @"string_value": value}]} options:0 error:nil];
    NSMutableData *reply = [NSMutableData data];
    curl_easy_setopt(client, CURLOPT_POSTFIELDS, body.bytes);
    curl_easy_setopt(client, CURLOPT_POSTFIELDSIZE, (long)body.length);
    curl_easy_setopt(client, CURLOPT_WRITEDATA, (__bridge void *)reply);
    CURLcode status = curl_easy_perform(client);
    long http = 0;
    curl_easy_getinfo(client, CURLINFO_RESPONSE_CODE, &http);
    if (status != CURLE_OK) {
        fprintf(stderr, "Could not register the scan destination: %s\n", curl_easy_strerror(status));
        return NO;
    }
    if (http == 401 || http == 403) {
        fprintf(stderr, "The printer requires an authorized registration account. Use --user USER; the password is read from your terminal.\n");
        return NO;
    }
    id json = [NSJSONSerialization JSONObjectWithData:reply options:0 error:nil];
    id rows = [json isKindOfClass:NSDictionary.class] ? json[@"response"] : nil;
    if (http == 200 && [rows isKindOfClass:NSArray.class]) {
        for (id item in rows) {
            if ([item isKindOfClass:NSDictionary.class] && [oid isEqual:item[@"key"]] &&
                [item[@"status"] isKindOfClass:NSNumber.class] && [item[@"status"] integerValue] == 0) return YES;
        }
    }
    fprintf(stderr, "The printer did not confirm the temporary scan destination (HTTP %ld).\n", http);
    return NO;
}

static NSString *eventKey(const uint8_t *packet, size_t count, NSString *name, NSString *function, BOOL *sequenced) {
    if (count <= 4 || packet[0] != 2 || packet[3] != 0x30) return nil;
    size_t length = strnlen((const char *)packet + 4, count - 4);
    NSString *text = [[NSString alloc] initWithBytes:packet + 4 length:length encoding:NSASCIIStringEncoding];
    if (!text) return nil;
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    for (NSString *part in [text componentsSeparatedByString:@";"]) {
        NSRange sep = [part rangeOfString:@"="];
        if (sep.location == NSNotFound) continue;
        NSString *key = [part substringToIndex:sep.location];
        if (fields[key]) return nil;
        fields[key] = [part substringFromIndex:NSMaxRange(sep)];
    }
    NSString *quoted = [NSString stringWithFormat:@"\"%@\"", name];
    if (!([fields[@"USER"] isEqual:name] || [fields[@"USER"] isEqual:quoted]) ||
        ![fields[@"FUNC"] isEqual:function] ||
        (fields[@"BUTTON"] && ![fields[@"BUTTON"] isEqual:@"SCAN"])) return nil;
    NSString *regid = fields[@"REGID"], *seq = fields[@"SEQ"];
    *sequenced = regid.length && seq.length;
    return *sequenced ? [NSString stringWithFormat:@"%@;%@", regid, seq] : text;
}

static int listenSocket(struct sockaddr_in printer, struct sockaddr_in *local) {
    int sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock < 0) return -1;
    printer.sin_port = htons(54925);
    socklen_t len = sizeof(*local);
    if (connect(sock, (const struct sockaddr *)&printer, sizeof(printer)) ||
        getsockname(sock, (struct sockaddr *)local, &len)) {
        close(sock); return -1;
    }
    close(sock);
    local->sin_port = htons(54925);
    sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock >= 0 && bind(sock, (const struct sockaddr *)local, sizeof(*local))) {
        close(sock); return -1;
    }
    if (sock >= 0) fcntl(sock, F_SETFD, FD_CLOEXEC);
    return sock;
}

static pid_t startScan(NSString *helper, NSString *address, NSString *path, NSString *dpi, NSString *mode) {
    char *args[] = {(char *)helper.fileSystemRepresentation, (char *)address.UTF8String,
                    (char *)dpi.UTF8String, (char *)mode.UTF8String, (char *)path.fileSystemRepresentation, NULL};
    pid_t pid = -1;
    int error = posix_spawn(&pid, args[0], NULL, NULL, args, environ);
    if (error) { fprintf(stderr, "Could not start dcp-scan: %s\n", strerror(error)); return -1; }
    fprintf(stderr, "Scan button pressed. Saving %s\n", path.fileSystemRepresentation);
    return pid;
}

static void finishScan(NSString *function, NSString *path) {
    if ([function isEqual:@"FILE"]) return;
    NSError *error = nil;
    if ([function isEqual:@"OCR"]) {
        NSURL *source = [NSURL fileURLWithPath:path];
        VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
        request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        if (@available(macOS 13.0, *)) request.automaticallyDetectsLanguage = YES;
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithURL:source options:@{}];
        if ([handler performRequests:@[request] error:&error]) {
            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            for (VNRecognizedTextObservation *observation in request.results) {
                NSString *text = [observation topCandidates:1].firstObject.string;
                if (text) [lines addObject:text];
            }
            NSURL *output = [source.URLByDeletingPathExtension URLByAppendingPathExtension:@"txt"];
            [[lines componentsJoinedByString:@"\n"] writeToURL:output atomically:YES encoding:NSUTF8StringEncoding error:&error];
            if (!error) fprintf(stderr, "Saved OCR text to %s\n", output.fileSystemRepresentation);
        }
    } else {
        NSTask *app = [NSTask new];
        if ([function isEqual:@"IMAGE"]) {
            app.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
            app.arguments = @[@"-b", @"com.apple.Preview", path];
        } else {
            // File paths are argv data; no part of a path becomes AppleScript source.
            app.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
            NSString *script = @"on run argv\n"
                "set scannedFile to POSIX file (item 1 of argv) as alias\n"
                "tell application id \"com.apple.mail\"\n"
                "set draft to make new outgoing message with properties {visible:true}\n"
                "tell content of draft to make new attachment with properties {file name:scannedFile} at after last paragraph\n"
                "activate\nend tell\nend run";
            app.arguments = @[@"-e", script, path];
        }
        if ([app launchAndReturnError:&error]) {
            [app waitUntilExit];
            if (app.terminationStatus) fprintf(stderr, "Could not open the %s destination. The scan is saved at %s\n",
                                              function.UTF8String, path.fileSystemRepresentation);
        }
    }
    if (error) fprintf(stderr, "%s: %s\n", function.UTF8String, error.localizedDescription.UTF8String);
}

static int run(CURL *client, int sock, struct in_addr source, NSString *localIP,
               NSString *name, NSString *helper, NSString *address, NSString *dest,
               NSString *function, NSString *dpi, NSString *mode) {
    struct pollfd descriptor = {.fd = sock, .events = POLLIN};
    NSMutableDictionary<NSString *, NSNumber *> *recent = [NSMutableDictionary dictionary];
    NSTimeInterval refresh = 0;
    int result = 0;
    pid_t child = -1;
    NSString *path = nil;
    dispatch_queue_t actions = dispatch_queue_create("scan-button-actions", DISPATCH_QUEUE_SERIAL);
    while (!stopping) @autoreleasepool {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (now >= refresh) {
            if (!registerTarget(client, name, localIP, function)) { result = 1; break; }
            if (!refresh) {
                fprintf(stderr, "Registered %s destination '%s'. Select it in the printer's Scan to PC settings. Press Control-C to stop.\n",
                        function.UTF8String, name.UTF8String);
            }
            refresh = now + 300;
        }
        if (child > 0) {
            int status = 0;
            if (waitpid(child, &status, WNOHANG) == child) {
                if (WIFEXITED(status) && WEXITSTATUS(status) == 0) {
                    fprintf(stderr, "Scan saved.\n");
                    dispatch_async(actions, ^{ @autoreleasepool { finishScan(function, path); } });
                } else {
                    fprintf(stderr, "Scan failed.\n");
                }
                child = -1;
            }
        }
        int ready = poll(&descriptor, 1, 500);
        if (ready < 0) {
            if (errno == EINTR) continue;
            perror("poll"); result = 1; break;
        }
        if (!ready) continue;
        uint8_t packet[1501];
        struct sockaddr_in sender = {0};
        socklen_t len = sizeof(sender);
        ssize_t count = recvfrom(sock, packet, sizeof(packet), 0, (struct sockaddr *)&sender, &len);
        if (count < 0 || count >= (ssize_t)sizeof(packet) || sender.sin_addr.s_addr != source.s_addr) continue;
        BOOL sequenced = NO;
        NSString *key = eventKey(packet, (size_t)count, name, function, &sequenced);
        if (!key) continue;
        sendto(sock, packet, (size_t)count, 0, (struct sockaddr *)&sender, len);
        for (NSString *old in recent.allKeys) if (recent[old].doubleValue <= now) [recent removeObjectForKey:old];
        if (recent[key] || child > 0 || recent.count >= 64) continue;
        recent[key] = @(now + (sequenced ? 120 : 3));
        NSString *file = [NSString stringWithFormat:@"Brother-%@.tiff", NSUUID.UUID.UUIDString];
        path = [dest stringByAppendingPathComponent:file];
        child = startScan(helper, address, path, dpi, mode);
    }
    if (child > 0) { kill(child, SIGTERM); waitpid(child, NULL, 0); }
    return result;
}

static void usage(void) {
    fprintf(stderr, "Usage: dcp-scan-button HOST[:HTTPS-PORT] PC-NAME FOLDER [--function file|image|email|ocr] "
                    "[--resolution XDPIxYDPI] [--mode color|gray|bw] [--user USER] [--ca CERT.pem | --pin sha256//BASE64]\n");
}

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc == 2 && !strcmp(argv[1], "--help")) { usage(); return 0; }
    if (argc < 4 || argc % 2) { usage(); return 2; }
    NSString *authority = @(argv[1]), *name = @(argv[2]), *destination = @(argv[3]);
    if ([authority rangeOfString:@"^[A-Za-z0-9.-]+(:[0-9]{1,5})?\\z"
                        options:NSRegularExpressionSearch].location == NSNotFound) { usage(); return 2; }
    NSURLComponents *endpoint = [NSURLComponents componentsWithString:[@"https://" stringByAppendingString:authority]];
    NSString *host = endpoint.host;
    NSInteger port = endpoint.port ? endpoint.port.integerValue : 443;
    if (!host.length || port < 1 || port > 65535) { usage(); return 2; }
    endpoint.path = @"/phoenix/mib";
    NSString *function = @"FILE", *dpi = @"300x300", *mode = @"color";
    const char *user = NULL, *ca = NULL, *pin = NULL;
    for (int i = 4; i < argc; i += 2) {
        if (!strcmp(argv[i], "--function")) function = @(argv[i+1]).uppercaseString;
        else if (!strcmp(argv[i], "--resolution")) dpi = @(argv[i+1]);
        else if (!strcmp(argv[i], "--mode")) mode = @(argv[i+1]);
        else if (!strcmp(argv[i], "--user") && !user) user = argv[i+1];
        else if (!strcmp(argv[i], "--ca") && !ca && !pin) ca = argv[i+1];
        else if (!strcmp(argv[i], "--pin") && !ca && !pin && !strncmp(argv[i+1], "sha256//", 8)) pin = argv[i+1];
        else { usage(); return 2; }
    }
    NSArray *supported = @[@"100x100", @"150x150", @"200x200", @"300x300", @"400x400",
                           @"600x600", @"600x1200", @"1200x1200", @"1200x2400"];
    if (!applicationNumbers()[function] || ![supported containsObject:dpi] ||
        ![@[@"color", @"gray", @"bw"] containsObject:mode]) { usage(); return 2; }
    destination = [NSURL fileURLWithPath:destination].URLByStandardizingPath.path;
    if ([name rangeOfString:@"^[A-Za-z0-9_-]{1,15}\\z" options:NSRegularExpressionSearch].location == NSNotFound) {
        fprintf(stderr, "Use an IPv4 address or DNS hostname and a PC name of 1–15 ASCII letters, digits, hyphens or underscores.\n"); return 2;
    }
    BOOL isDir = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:destination isDirectory:&isDir] || !isDir ||
        access(destination.fileSystemRepresentation, W_OK | X_OK)) { fprintf(stderr, "Choose an existing writable folder.\n"); return 2; }
    char exe[PATH_MAX];
    uint32_t size = sizeof(exe);
    if (_NSGetExecutablePath(exe, &size)) { fprintf(stderr, "Cannot resolve program path.\n"); return 1; }
    NSString *helper = [[@(exe).stringByResolvingSymlinksInPath stringByDeletingLastPathComponent]
                            stringByAppendingPathComponent:@"dcp-scan"];
    if (access(helper.fileSystemRepresentation, X_OK)) { fprintf(stderr, "Install dcp-scan beside dcp-scan-button.\n"); return 1; }
    struct addrinfo hints = {.ai_family = AF_INET, .ai_socktype = SOCK_DGRAM}, *resolved = NULL;
    if (getaddrinfo(host.UTF8String, NULL, &hints, &resolved)) { fprintf(stderr, "Could not resolve printer IPv4 address.\n"); return 1; }
    struct sockaddr_in printer = *(struct sockaddr_in *)resolved->ai_addr, local = {0};
    freeaddrinfo(resolved);
    int sock = listenSocket(printer, &local);
    if (sock < 0) { perror("Cannot listen on UDP 54925"); return 1; }
    char ip[INET_ADDRSTRLEN], ownIP[INET_ADDRSTRLEN];
    inet_ntop(AF_INET, &printer.sin_addr, ip, sizeof(ip));
    inet_ntop(AF_INET, &local.sin_addr, ownIP, sizeof(ownIP));
    NSString *url = endpoint.URL.absoluteString;
    NSString *route = [NSString stringWithFormat:@"%@:%ld:%s", host, (long)port, ip];
    CURL *client = curl_easy_init();
    if (!client) { close(sock); return 1; }
    struct curl_slist *routes = curl_slist_append(NULL, route.UTF8String);
    struct curl_slist *headers = curl_slist_append(NULL, "Content-Type: application/json");
    curl_easy_setopt(client, CURLOPT_URL, url.UTF8String);
    curl_easy_setopt(client, CURLOPT_PROXY, "");
    curl_easy_setopt(client, CURLOPT_RESOLVE, routes);
    curl_easy_setopt(client, CURLOPT_HTTPHEADER, headers);
    curl_easy_setopt(client, CURLOPT_WRITEFUNCTION, appendResponse);
    curl_easy_setopt(client, CURLOPT_CONNECTTIMEOUT, 4L);
    curl_easy_setopt(client, CURLOPT_TIMEOUT, 12L);
    curl_easy_setopt(client, CURLOPT_NOSIGNAL, 1L);
    if (ca) curl_easy_setopt(client, CURLOPT_CAINFO, ca);
    if (pin) {
        // A user-provided public key is the trust anchor for a self-signed
        // printer. An unavailable pinning backend must fail closed.
        if (curl_easy_setopt(client, CURLOPT_PINNEDPUBLICKEY, pin) != CURLE_OK) {
            fprintf(stderr, "This TLS backend does not support printer key pinning.\n"); return 1;
        }
        curl_easy_setopt(client, CURLOPT_SSL_VERIFYPEER, 0L);
        curl_easy_setopt(client, CURLOPT_SSL_VERIFYHOST, 0L);
    }
    if (user) {
        char password[512];
        if (!readpassphrase("Printer registration password: ", password, sizeof(password), RPP_REQUIRE_TTY)) {
            fprintf(stderr, "Cannot read the registration password from the terminal.\n"); return 1;
        }
        curl_easy_setopt(client, CURLOPT_HTTPAUTH, (long)CURLAUTH_DIGEST);
        curl_easy_setopt(client, CURLOPT_USERNAME, user);
        curl_easy_setopt(client, CURLOPT_PASSWORD, password);
        memset_s(password, sizeof(password), 0, sizeof(password));
    }
    signal(SIGINT, stopListener); signal(SIGTERM, stopListener);
    umask(077);
    int result = run(client, sock, printer.sin_addr, @(ownIP), name, helper, @(ip), destination, function, dpi, mode);
    curl_easy_cleanup(client); curl_slist_free_all(routes); curl_slist_free_all(headers); close(sock);
    return result;
} }
