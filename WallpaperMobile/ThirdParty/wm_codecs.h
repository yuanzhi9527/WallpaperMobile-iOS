/* Decoders used by the Steam depot / CM pipeline.
 *
 * Everything Steam sends is compressed with one of: gzip (CMulti batching),
 * zstd ("VSZa" chunks), LZMA1 ("VZa" chunks) or deflate inside a zip local
 * header ("PK\x03\x04" chunks). iOS ships zlib but neither zstd nor LZMA, so
 * those two are vendored (see ThirdParty/README.md).
 */
#ifndef WM_CODECS_H
#define WM_CODECS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// zstd frame -> raw bytes. Returns bytes written, or -1.
long wm_zstd_decompress(const void *src, size_t srcLen, void *dst, size_t dstCapacity);

/// Raw LZMA1 stream with the 5-byte properties block (1 byte lc/lp/pb +
/// 4 bytes little-endian dictionary size). Returns bytes written, or -1.
long wm_lzma_decompress(const uint8_t *props5,
                        const void *src, size_t srcLen,
                        void *dst, size_t dstCapacity);

/// gzip (RFC 1952) -> raw bytes. Returns bytes written, or -1.
long wm_gunzip(const void *src, size_t srcLen, void *dst, size_t dstCapacity);

/// Raw deflate (RFC 1951, no header) -> raw bytes. Returns bytes written, or -1.
long wm_inflate_raw(const void *src, size_t srcLen, void *dst, size_t dstCapacity);

#ifdef __cplusplus
}
#endif

#endif /* WM_CODECS_H */