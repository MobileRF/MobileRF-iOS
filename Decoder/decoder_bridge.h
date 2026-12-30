// SPDX-License-Identifier: GPL-2.0-or-later
#ifndef MRF_DECODER_BRIDGE_H
#define MRF_DECODER_BRIDGE_H
#include <stdint.h>

// Zero-initialize once per recording. Pass expanded P packets, NULL to
// finish a burst. Returned UTF-8 JSON lines belong to the caller (free).
#define MRF_WORDS 2401
char *mrf_feed(int32_t state[MRF_WORDS], const uint8_t *packet, int length, int fsk);
#endif
