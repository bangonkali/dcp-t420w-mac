// SPDX-License-Identifier: MIT
// CUPS raster to the DCP-T420W's framed JPEG page language.
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <cups/cups.h>
#include <cups/ppd.h>
#include <cups/raster.h>
#include <fcntl.h>
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "raster-input.h"

typedef struct {
    const char *name;
    unsigned char code;
    const char *pjl;
} paper_t;

static const paper_t papers[] = {
    {"Letter", 0x00, "LETTER"}, {"A4", 0x01, "A4"}, {"A6", 0x0b, "A6"},
    {"4x6", 0x14, NULL}, {"3.5x5", 0x18, NULL}, {"5x7", 0x19, NULL},
    {"Legal", 0x02, "LEGAL"}, {"B5", 0x04, "JISB5"}, {"A5", 0x07, "A5"},
    {"215x345mm", 0x2f, "INDIALEGAL"}, {"Oficio", 0x30, "MEXICANLEGAL"}
};

typedef struct {
    const char *name, *pjl;
    unsigned char code, engine_y;
} medium_t;

static const medium_t media[] = {
    {"Stationery", "REGULAR", 0, 2}, {"StationeryInkjet", "THICK2", 1, 3},
    {"PhotographicGlossy", "GLOSSY", 6, 3}
};

typedef struct {
    const paper_t *paper;
    const medium_t *medium;
    bool gray, borderless;
    int width, height; // physical sheet at 600 dpi
} ticket_t;

static bool read_ticket(ppd_file_t *ppd, const char *options, ticket_t *ticket) {
    cups_option_t *parsed = NULL;
    int count = cupsParseOptions(options, 0, &parsed);
    ppdMarkDefaults(ppd);
    cupsMarkOptions(ppd, count, parsed);
    cupsFreeOptions(count, parsed);
    const ppd_size_t *size = ppdPageSize(ppd, NULL);
    const ppd_choice_t *color = ppdFindMarkedChoice(ppd, "ColorModel");
    const ppd_choice_t *stock = ppdFindMarkedChoice(ppd, "MediaType");
    if (!size || !color || !stock || ppdConflicts(ppd)) return false;

    for (size_t i = 0; i < sizeof(papers) / sizeof(*papers); ++i) {
        size_t len = strlen(papers[i].name);
        if (strncmp(size->name, papers[i].name, len)) continue;
        const char *suffix = size->name + len;
        if (*suffix && strcmp(suffix, ".Borderless")) continue;
        ticket->paper = &papers[i];
        ticket->borderless = *suffix != '\0';
        break;
    }
    for (size_t i = 0; i < sizeof(media) / sizeof(*media); ++i)
        if (!strcmp(stock->choice, media[i].name)) ticket->medium = &media[i];
    ticket->gray = !strcmp(color->choice, "Gray");
    ticket->width = (int)lround(size->width * 600.0 / 72);
    ticket->height = (int)lround(size->length * 600.0 / 72);
    return ticket->paper && ticket->medium && (ticket->gray || !strcmp(color->choice, "RGB")) &&
        ticket->width > 140 && ticket->width <= 5100 && ticket->height > 140 && ticket->height <= 8400;
}

#define UEL "\033%-12345X"
#define BRJPC "\033|\002\000\360"

static void job_start(const ticket_t *ticket) {
    static const unsigned char padding[4096] = {0};
    time_t now = time(NULL);
    char stamp[32];
    struct tm local;
    localtime_r(&now, &local);
    strftime(stamp, sizeof(stamp), "%Y%m%d%H%M%S", &local);
    fputs(UEL "@PJL\n@PJL JOB\n", stdout);
    printf("@PJL SET RENDERMODE=%s\n@PJL SET COLORADAPT=%s\n@PJL SET MEDIATYPE=%s\n",
           ticket->gray ? "GRAYSCALE" : "COLOR", ticket->gray ? "OFF" : "ON", ticket->medium->pjl);
    if (ticket->paper->pjl) printf("@PJL SET PAPER=%s\n", ticket->paper->pjl);
    printf("@PJL SET COPIES=1\n@PJL SET ORIENTATION=PORTRAIT\n@PJL SET DUPLEX=OFF\n"
           "@PJL SET PRINTQUALITY=NORMAL\n@PJL SET JOBTIME=%s\n@PJL SET SOURCETRAY=AUTO\n"
           "@PJL SET OUTBIN=AUTO\n@PJL SET BRIMAGEROTATION=ROTATED\n@PJL ENTER LANGUAGE=BRJPC\n", stamp);
    fwrite(padding, 1, sizeof(padding), stdout);
    fwrite(BRJPC "\033@", 1, 7, stdout);
}

static void little16(int n) {
    unsigned value = (unsigned)n;
    putchar(value & 255);
    putchar((value >> 8) & 255);
}

static void write_page(const ticket_t *ticket, CFDataRef jpeg, int width, int height) {
    fwrite(BRJPC, 1, 5, stdout);
    // Engine resolution (R) and source image resolution (q) are separate fields.
    fwrite("R\003", 1, 2, stdout);
    putchar(ticket->medium->engine_y);
    fwrite("q\002\002p", 1, 4, stdout);
    little16(width);
    little16(height);
    putchar('I');
    putchar(ticket->gray ? 0xf0 : 0xf1);
    fwrite("D\360N\005", 1, 4, stdout);
    putchar(ticket->medium->code);
    fwrite("T\003s", 1, 3, stdout);
    putchar(ticket->paper->code);
    putchar('S');
    for (int i = 0; i < 4; ++i) little16(ticket->borderless ? -60 : 70);
    fwrite("h\0y\0Y\0\0X\0\0", 1, 10, stdout);

    CFIndex remaining = CFDataGetLength(jpeg);
    const unsigned char *next = CFDataGetBytePtr(jpeg);
    while (remaining && !ferror(stdout)) {
        int length = remaining > 4096 ? 4096 : (int)remaining;
        putchar('G');
        little16(length);
        putchar(0);
        fwrite(next, 1, length, stdout);
        next += length;
        remaining -= length;
    }
    fwrite("G\0\0\377", 1, 4, stdout);
}

// The driver for this device profile must rotate the page by 180 degrees before
// encoding. The input can be the complete sheet or Apple's inset printable band.
static bool read_image(cups_raster_t *raster, const cups_page_header2_t *h, const ticket_t *ticket,
                       int width, int height, unsigned char *pixels, int channels) {
    int bpp = h->cupsBitsPerPixel / 8;
    int in_w = (int)h->cupsWidth, in_h = (int)h->cupsHeight;
    int inset = ticket->borderless ? 0 : 142; // two 3 mm margins at 600 dpi
    if ((abs(in_w - ticket->width) > 2 && abs(in_w - ticket->width + inset) > 2) ||
        (abs(in_h - ticket->height) > 2 && abs(in_h - ticket->height + inset) > 2)) return false;
    int x_shift = (width - in_w) / 2, y_shift = (height - in_h) / 2;
    size_t stride = (size_t)width * channels;
    unsigned char *row = malloc(h->cupsBytesPerLine);
    if (!row) return false;
    bool ok = true;
    for (int y = 0; y < in_h; ++y) {
        if (cupsRasterReadPixels(raster, row, h->cupsBytesPerLine) != h->cupsBytesPerLine) {
            ok = false;
            break;
        }
        int dest_y = height - 1 - y - y_shift;
        if (dest_y < 0 || dest_y >= height) continue;
        unsigned char *out = pixels + (size_t)dest_y * stride;
        for (int x = 0; x < width; ++x) {
            int src = width - 1 - x - x_shift;
            if (src < 0) src = 0;
            if (src >= in_w) src = in_w - 1;
            const unsigned char *p = row + (size_t)src * bpp;
            if (channels == 3 && bpp == 3) { memcpy(out, p, 3); }
            else if (channels == 3) { memset(out, *p, 3); }
            else { *out = bpp == 1 ? *p : (77 * p[0] + 150 * p[1] + 29 * p[2] + 128) >> 8; }
            out += channels;
        }
    }
    free(row);
    if (!ok) return false;
    // Duplicate the nearest image line into the borderless overspray region.
    int first = height - in_h - y_shift, last = height - 1 - y_shift;
    for (int y = 0; y < first; ++y) memcpy(pixels + (size_t)y * stride, pixels + (size_t)first * stride, stride);
    for (int y = last + 1; y < height; ++y) memcpy(pixels + (size_t)y * stride, pixels + (size_t)last * stride, stride);
    return true;
}

static CFDataRef encode_jpeg(unsigned char *pixels, int width, int height, int channels) {
    size_t stride = (size_t)width * channels;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(channels == 1 ? kCGColorSpaceGenericGrayGamma2_2 : kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels, stride * height, NULL);
    CGImageRef image = (space && provider) ? CGImageCreate(width, height, 8, 8 * channels, stride, space,
        kCGImageAlphaNone, provider, NULL, false, kCGRenderingIntentDefault) : NULL;
    CFMutableDataRef data = CFDataCreateMutable(NULL, 0);
    CGImageDestinationRef dest = data ? CGImageDestinationCreateWithData(data, CFSTR("public.jpeg"), 1, NULL) : NULL;
    const double quality = 1.0;
    CFNumberRef level = CFNumberCreate(NULL, kCFNumberDoubleType, &quality);
    const void *key = kCGImageDestinationLossyCompressionQuality, *value = level;
    CFDictionaryRef opts = level ? CFDictionaryCreate(NULL, &key, &value, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks) : NULL;
    bool ok = false;
    if (image && dest && opts) {
        CGImageDestinationAddImage(dest, image, opts);
        ok = CGImageDestinationFinalize(dest);
    }
    if (opts) CFRelease(opts);
    if (level) CFRelease(level);
    if (dest) CFRelease(dest);
    if (image) CGImageRelease(image);
    if (space) CGColorSpaceRelease(space);
    if (provider) CGDataProviderRelease(provider);
    if (!ok && data) { CFRelease(data); return NULL; }
    return data;
}

static bool convert(cups_raster_t *raster, raster_input_t *input, const ticket_t *ticket) {
    int channels = ticket->gray ? 1 : 3;
    int inset = ticket->borderless ? -120 : 142;
    int width = ticket->width - inset, height = ticket->height - inset;
    size_t bytes = (size_t)width * height * channels;
    cups_page_header2_t h;
    unsigned page = 0;
    size_t header_size = raster_header_size(input);
    while (!job_canceled) {
        uint64_t before = input->delivered;
        input->header_left = header_size;
        if (!cupsRasterReadHeader2(raster, &h)) {
            if (input->failed || input->delivered != before) return false;
            break;
        }
        input->header_left = 0;
        if (h.HWResolution[0] != 600 || h.HWResolution[1] != 600 || h.NumCopies > 1 ||
            h.cupsBitsPerColor != 8 || h.cupsColorOrder != CUPS_ORDER_CHUNKED ||
            !((h.cupsColorSpace == CUPS_CSPACE_SRGB && h.cupsBitsPerPixel == 24) ||
              (h.cupsColorSpace == CUPS_CSPACE_SW && h.cupsBitsPerPixel == 8)) ||
            h.cupsWidth > 5200 || h.cupsHeight > 8402 || !h.cupsWidth || !h.cupsHeight ||
            h.cupsBytesPerLine < h.cupsWidth * (h.cupsBitsPerPixel / 8) || h.cupsBytesPerLine > 16384) {
            fputs("ERROR: Unsupported Fine raster format or page size.\n", stderr);
            return false;
        }
        input->rows_left = h.cupsHeight;
        input->row_bytes = h.cupsBytesPerLine;
        input->bpp = h.cupsBitsPerPixel / 8;
        input->row_left = input->repeat = input->packet_left = 0;
        unsigned char *pixels = malloc(bytes);
        bool valid = pixels && read_image(raster, &h, ticket, width, height, pixels, channels);
        CFDataRef jpeg = valid ? encode_jpeg(pixels, width, height, channels) : NULL;
        free(pixels);
        if (!jpeg) {
            fputs("ERROR: Could not read or encode the selected Fine page.\n", stderr);
            return false;
        }
        if (!page) job_start(ticket);
        write_page(ticket, jpeg, width, height);
        CFRelease(jpeg);
        ++page;
        if (ferror(stdout)) return false;
    }
    if (!page || job_canceled) return false;
    fputs("\033@" UEL "@PJL EOJ\n" UEL, stdout);
    return fflush(stdout) == 0;
}

int main(int argc, char **argv) {
    if ((argc != 6 && argc != 7) || !getenv("PPD")) return 1;
    ppd_file_t *ppd = ppdOpenFile(getenv("PPD"));
    ticket_t ticket = {0};
    if (!ppd || !read_ticket(ppd, argv[5], &ticket)) {
        fputs("ERROR: Unsupported Fine print options or missing PPD.\n", stderr);
        if (ppd) ppdClose(ppd);
        return 1;
    }
    ppdClose(ppd);
    int fd = argc == 7 ? open(argv[6], O_RDONLY) : STDIN_FILENO;
    if (fd < 0) { perror("ERROR: Open raster"); return 1; }
    signal(SIGTERM, cancel_job);
    raster_input_t input = {.fd = fd};
    cups_raster_t *raster = cupsRasterOpenIO(read_raster, &input, CUPS_RASTER_READ);
    bool ok = raster && convert(raster, &input, &ticket);
    if (raster) cupsRasterClose(raster);
    if (fd != STDIN_FILENO) close(fd);
    return ok ? 0 : 1;
}
