#include "GuestSIMD.h"
#include <string.h>

// A single vector instruction. Operands are copies, never guest pointers.
#if defined(__aarch64__) && defined(__ARM_FEATURE_AES)
#include <arm_neon.h>
int guest_aesd(uint64_t *dst, uint64_t low, uint64_t high, int operation) {
    uint64_t src[2] = { low, high };
    uint8x16_t a = vld1q_u8((const uint8_t *)dst);
    uint8x16_t b = vld1q_u8((const uint8_t *)src);
    switch (operation) {
        case 0: a = vaeseq_u8(a,b); break;
        case 1: a = vaesdq_u8(a,b); break;
        case 2: a = vaesmcq_u8(b); break;
        case 3: a = vaesimcq_u8(b); break;
        default: return 0;
    }
    vst1q_u8((uint8_t *)dst,a);
    return 1;
}
#elif defined(__x86_64__) && defined(__clang__)
#include <emmintrin.h>
#include <wmmintrin.h>
#include <cpuid.h>
__attribute__((target("aes")))
static void execute_aesd(uint64_t *dst, uint64_t low, uint64_t high, int operation) {
    __m128i x;
    memcpy(&x, dst, sizeof(x));
    __m128i b = _mm_set_epi64x(high,low);
    if (operation == 0) x = _mm_aesenclast_si128(_mm_xor_si128(x,b), _mm_setzero_si128());
    else if (operation == 2) x = _mm_aesenc_si128(_mm_aesdeclast_si128(b,_mm_setzero_si128()),_mm_setzero_si128());
    else if (operation == 3) x = _mm_aesimc_si128(b);
    else x = _mm_aesdeclast_si128(_mm_xor_si128(x,b), _mm_setzero_si128());
    memcpy(dst, &x, sizeof(x));
}
int guest_aesd(uint64_t *dst, uint64_t low, uint64_t high, int operation) {
    unsigned a,b,c,d;
    if (!__get_cpuid(1,&a,&b,&c,&d) || !(c & bit_AES)) return 0;
    execute_aesd(dst,low,high,operation);
    return 1;
}
#else
int guest_aesd(uint64_t *dst, uint64_t low, uint64_t high, int operation) { return 0; }
#endif
