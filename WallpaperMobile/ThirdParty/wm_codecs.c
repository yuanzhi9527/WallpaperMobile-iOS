#include "wm_codecs.h"

#include <stdlib.h>
#include <string.h>

#include "LzmaDec.h"

/* zstd_single.c is compiled as its own translation unit; only the two public
 * entry points are needed here. */
extern size_t ZSTD_decompress(void *dst, size_t dstCapacity, const void *src, size_t srcSize);
extern unsigned ZSTD_isError(size_t code);

long wm_zstd_decompress(const void *src, size_t srcLen, void *dst, size_t dstCapacity) {
    size_t n = ZSTD_decompress(dst, dstCapacity, src, srcLen);
    if (ZSTD_isError(n)) {
        return -1;
    }
    return (long)n;
}

static void *wm_alloc(ISzAllocPtr p, size_t size) {
    (void)p;
    return malloc(size);
}

static void wm_free(ISzAllocPtr p, void *address) {
    (void)p;
    free(address);
}

long wm_lzma_decompress(const uint8_t *props5,
                        const void *src, size_t srcLen,
                        void *dst, size_t dstCapacity) {
    if (props5 == NULL || src == NULL || dst == NULL || dstCapacity == 0) {
        return -1;
    }

    ISzAlloc alloc;
    alloc.Alloc = wm_alloc;
    alloc.Free = wm_free;

    CLzmaDec state;
    LzmaDec_Construct(&state);
    if (LzmaDec_Allocate(&state, props5, LZMA_PROPS_SIZE, &alloc) != SZ_OK) {
        return -1;
    }

    LzmaDec_Init(&state);

    SizeT destLen = (SizeT)dstCapacity;
    SizeT inLen = (SizeT)srcLen;
    ELzmaStatus status = LZMA_STATUS_NOT_SPECIFIED;
    SRes res = LzmaDec_DecodeToBuf(&state, (Byte *)dst, &destLen,
                                   (const Byte *)src, &inLen,
                                   LZMA_FINISH_ANY, &status);
    LzmaDec_Free(&state, &alloc);

    if (res != SZ_OK) {
        return -1;
    }
    if (status == LZMA_STATUS_NEEDS_MORE_INPUT || destLen == 0) {
        return -1;
    }
    return (long)destLen;
}