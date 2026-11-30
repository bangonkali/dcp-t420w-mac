/* SPDX-License-Identifier: MIT
 * Raster stream reader from hwisu/DCP-T420W v1.5.1. See LICENSE.hwisu.
 */
#ifndef DCP_RASTER_INPUT_H
#define DCP_RASTER_INPUT_H

#include <cups/raster.h>
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

/*
 * Cancellation flag, set from SIGTERM by the scheduler.
 */
static volatile sig_atomic_t job_canceled = 0;

static void
cancel_job(int sig)
{
  (void)sig;
  job_canceled = 1;
}

/*
 * libcups returns 0 for both EOF and a short/invalid page header, and can
 * prefetch the next header while decoding compressed pixels. Keep read-ahead
 * here instead, so bytes handed to libcups identify the actual page boundary.
 * Frame compressed packets without decoding their pixels; this keeps reads
 * in blocks while preventing libcups from buffering the next page's header.
 */
typedef struct
{
  int fd, failed, compressed;
  size_t header_left, offset, available;
  uint64_t delivered;
  unsigned rows_left, row_bytes, row_left, repeat, bpp, packet_left;
  unsigned char sync[4];
  unsigned char buffer[65536];
} raster_input_t;

static size_t
frame_pixels(raster_input_t *input, const unsigned char *data, size_t length)
{
  size_t used = 0;

  while (used < length && input->rows_left)
  {
    if (input->packet_left)
    {
      size_t count = input->packet_left;
      if (count > length - used)
        count = length - used;
      used += count;
      input->packet_left -= (unsigned)count;
    }
    else if (!input->repeat)
    {
      input->repeat = (unsigned)data[used++] + 1;
      if (input->repeat > input->rows_left)
        input->repeat = input->rows_left;
      input->row_left = input->row_bytes;
    }
    else
    {
      unsigned control = data[used++];
      unsigned pixels = control < 128 ? control + 1 : 257 - control;
      unsigned decoded = pixels * input->bpp;

      if (control == 128) /* White fill to the end of this row. */
        input->row_left = 0;
      else
      {
        if (decoded > input->row_left)
          decoded = input->row_left;
        input->packet_left = control < 128 ? input->bpp : decoded;
        input->row_left -= decoded;
      }
    }

    if (input->repeat && !input->row_left && !input->packet_left)
    {
      input->rows_left -= input->repeat;
      input->repeat = 0;
    }
  }

  return (used);
}

static ssize_t
read_raster(void *context, unsigned char *buffer, size_t length)
{
  raster_input_t *input = context;
  ssize_t count;

  if (job_canceled)
    return (-1);

  if (input->header_left)
  {
    if (length > input->header_left)
      length = input->header_left;
  }

  if (input->offset == input->available)
  {
    do
      count = read(input->fd, input->buffer, sizeof(input->buffer));
    while (count < 0 && errno == EINTR && !job_canceled);

    if (count < 0)
      input->failed = 1;
    if (count <= 0)
      return (count);
    input->offset = 0;
    input->available = (size_t)count;
  }

  if (length > input->available - input->offset)
    length = input->available - input->offset;
  if (input->compressed && !input->header_left)
    length = frame_pixels(input, input->buffer + input->offset, length);
  memcpy(buffer, input->buffer + input->offset, length);
  if (input->delivered < sizeof(input->sync))
  {
    size_t sync_bytes = sizeof(input->sync) - (size_t)input->delivered;
    if (sync_bytes > length)
      sync_bytes = length;
    memcpy(input->sync + input->delivered, buffer, sync_bytes);
  }
  input->offset += length;
  input->delivered += length;
  if (input->header_left)
    input->header_left -= length;
  return ((ssize_t)length);
}

static size_t
raster_header_size(raster_input_t *input)
{
  int apple = !memcmp(input->sync, "UNIR", 4) || !memcmp(input->sync, "RINU", 4);
  input->compressed = !memcmp(input->sync, "RaS2", 4) || !memcmp(input->sync, "2SaR", 4) || apple;
  if (apple)
    return 32;
  if (!memcmp(input->sync, "RaSt", 4) || !memcmp(input->sync, "tSaR", 4))
    return sizeof(cups_page_header_t);
  return sizeof(cups_page_header2_t);
}

#endif
