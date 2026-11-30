/* Standalone test harness for the vendored decoders. Not part of the app.
 * Build: clang -O1 -I. wm_codecs.c LzmaDec.c zstd_single.c wmtest.c -o wmtest.exe
 * Run:   wmtest lzma <propsHex> <compressed> <expected>
 *        wmtest zstd <compressed> <expected>
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "wm_codecs.h"

static unsigned char *readFile(const char *path, size_t *len) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    unsigned char *buffer = (unsigned char *)malloc((size_t)size + 1);
    if (fread(buffer, 1, (size_t)size, f) != (size_t)size) {
        fclose(f);
        free(buffer);
        return NULL;
    }
    fclose(f);
    *len = (size_t)size;
    return buffer;
}

int main(int argc, char **argv) {
    if (argc < 4) {
        fprintf(stderr, "usage: wmtest lzma <propsHex> <in> <expected> | wmtest zstd <in> <expected>\n");
        return 2;
    }

    const char *mode = argv[1];
    const char *srcPath;
    const char *expectedPath;
    unsigned char props[5] = {0};
    size_t argIndex = 3;

    if (strcmp(mode, "lzma") == 0) {
        if (strlen(argv[2]) != 10) {
            fprintf(stderr, "lzma props must be 10 hex chars\n");
            return 2;
        }
        for (int i = 0; i < 5; i++) {
            unsigned value = 0;
            sscanf(argv[2] + i * 2, "%2x", &value);
            props[i] = (unsigned char)value;
        }
    }
    srcPath = argv[argIndex++];
    expectedPath = argv[argIndex++];

    size_t srcLen = 0, expectedLen = 0;
    unsigned char *src = readFile(srcPath, &srcLen);
    unsigned char *expected = readFile(expectedPath, &expectedLen);
    if (!src || !expected) {
        fprintf(stderr, "cannot read input files\n");
        return 2;
    }

    unsigned char *out = (unsigned char *)malloc(expectedLen + 1);
    long written;
    if (strcmp(mode, "lzma") == 0) {
        written = wm_lzma_decompress(props, src, srcLen, out, expectedLen);
    } else {
        written = wm_zstd_decompress(src, srcLen, out, expectedLen);
    }

    if (written < 0) {
        fprintf(stderr, "decode failed (%ld)\n", written);
        return 1;
    }
    if ((size_t)written != expectedLen) {
        fprintf(stderr, "length mismatch: %ld != %zu\n", written, expectedLen);
        return 1;
    }
    if (memcmp(out, expected, expectedLen) != 0) {
        fprintf(stderr, "content mismatch\n");
        return 1;
    }
    printf("ok %s %zu bytes\n", mode, expectedLen);
    return 0;
}