#include "decoder_bridge.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>

// TX-7B example from upstream thermopro_tx7b.c, PCM at 108 us/bit.
static void test_fsk(void) {
    uint8_t bytes[] = {0xaa,0xaa,0xaa,0xaa,0xd2,0x55,0x2d,0xd4,0xe8,0,0x29,0x30,0x17,
                       0xaa,0x55,0xaa,0x83,0xd2,0xd2,0xd2,0xd2,0xd2,0};
    int32_t s[MRF_WORDS] = {0};
    int width = 0, high = 1;
    for (int i=0; i<sizeof(bytes)*8; ++i) {
        int bit = (bytes[i/8] >> (7-i%8)) & 1;
        if (bit != high) {
            uint8_t p[] = {80,0,0,0,width,(width>>8)|(high<<7)};
            char *line = mrf_feed(s, p, sizeof p, 1);
            assert(!line);
            high = bit;
            width = 0;
        }
        width += 108;
    }
    char *line = mrf_feed(s, NULL, 0, 1);
    assert(line && strstr(line,"ThermoPro-TX7B"));
    free(line);
}

int main(void) {
    test_fsk();
    int32_t s[MRF_WORDS] = {0};
    uint8_t bytes[] = {42, 0x80, 225, 0xf0};
    uint8_t crc = 0x6c;
    for (int i=0; i<4; ++i) {
        crc ^= bytes[i];
        for (int j=0; j<8; ++j) crc = (crc<<1) ^ ((crc&128) ? 0x31 : 0);
    }
    for (int r=0; r<4; ++r) {
        for (int i=0; i<=36; ++i) {
            int bit = i==36 ? 0 : i<28 ? (bytes[i/8] >> (7-i%8)) & 1 : (crc >> (35-i)) & 1;
            int gap = i==36 ? 4000 : bit ? 2000 : 1000;
            uint8_t p[] = {80,0,0,0,244,129,gap,gap>>8};
            char *line = mrf_feed(s, p, sizeof p, 0);
            assert(!line);
        }
    }
    char *line = mrf_feed(s, NULL, 0, 0);
    assert(line && strstr(line, "Rubicson-Temperature") && strstr(line,"22.5"));
    free(line);
    assert(!mrf_feed(s, NULL, 0, 0));
}
