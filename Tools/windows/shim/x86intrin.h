/* Minimal x86intrin.h shim.
 *
 * The Swift toolchain's clang headers include <x86intrin.h>, but the only
 * MSVC headers on this machine are from Visual Studio 2010, which predates
 * that file. Swift only needs the declaration soup to parse Foundation, so
 * forwarding to the SSE/AVX headers that DO exist is enough for -typecheck.
 *
 * This file is NOT part of the iOS build; it exists only so the local
 * Windows type-checking script can run.
 */
#ifndef WM_SHIM_X86INTRIN_H
#define WM_SHIM_X86INTRIN_H

#include <intrin.h>
#include <mmintrin.h>
#include <xmmintrin.h>
#include <emmintrin.h>
#include <pmmintrin.h>
#include <tmmintrin.h>
#include <smmintrin.h>
#include <nmmintrin.h>
#include <wmmintrin.h>

#endif
