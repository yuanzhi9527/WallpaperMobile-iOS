/* gzip / raw-deflate helpers. Kept in a separate translation unit so the
 * vendored decoders can be unit-tested without linking zlib. iOS ships
 * libz.tbd; the app target links it with -lz. */
#include "wm_codecs.h"

#include <string.h>
#include <zlib.h>

static long wm_inflate(const void *src, size_t srcLen, void *dst, size_t dstCapacity, int windowBits) {
    if (src == NULL || dst == NULL) {
        return -1;
    }
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, windowBits) != Z_OK) {
        return -1;
    }
    stream.next_in = (Bytef *)src;
    stream.avail_in = (uInt)srcLen;
    stream.next_out = (Bytef *)dst;
    stream.avail_out = (uInt)dstCapacity;

    int rc = inflate(&stream, Z_FINISH);
    long produced = (long)stream.total_out;
    inflateEnd(&stream);

    if (rc != Z_STREAM_END && rc != Z_OK && rc != Z_BUF_ERROR) {
        return -1;
    }
    if (produced <= 0) {
        return -1;
    }
    return produced;
}

long wm_gunzip(const void *src, size_t srcLen, void *dst, size_t dstCapacity) {
    // 16 + MAX_WBITS tells zlib to expect a gzip wrapper.
    return wm_inflate(src, srcLen, dst, dstCapacity, 16 + MAX_WBITS);
}

long wm_inflate_raw(const void *src, size_t srcLen, void *dst, size_t dstCapacity) {
    // Negative windowBits selects raw deflate (no zlib header).
    return wm_inflate(src, srcLen, dst, dstCapacity, -MAX_WBITS);
}