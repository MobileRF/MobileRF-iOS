// SPDX-License-Identifier: GPL-2.0-or-later
#include "decoder_bridge.h"
#include "rtl_433_devices.h"
#include "pulse_data.h"
#include "pulse_slicer.h"
#include <stdlib.h>
#include <string.h>

static const struct { const r_device *device; unsigned id; } registry[] = {
#include "rtl433/registry.inc"
};

typedef struct {
    char *lines;
    size_t length;
} result_t;

static void discard(r_device *dev, int level, data_t *data) {
    data_free(data);
}

static void report(r_device *dev, data_t *data) {
    result_t *out = dev->output_ctx;
    char *line = data_print_jsons_dup(data);
    data_free(data);
    if (!line) return;
    size_t n = strlen(line);
    if (out->length + n < 65536) {
        char *p = realloc(out->lines, out->length + n + 2);
        if (p) {
            out->lines = p;
            memcpy(p + out->length, line, n);
            out->length += n;
            p[out->length++] = '\n';
            p[out->length] = 0;
        }
    }
    free(line);
}

static void run(const pulse_data_t *p, int fsk, result_t *out) {
    size_t before = out->length;
    // As upstream, give more selective protocols first chance.
    for (unsigned priority = 0; priority <= 10 && before == out->length; priority += 5) {
        for (size_t i = 0; i < sizeof registry / sizeof *registry; ++i) {
            const r_device *src = registry[i].device;
            if (src->priority != priority || (src->modulation >= FSK_DEMOD_MIN_VAL) != fsk) continue;
            r_device d = *src;
            d.protocol_num = registry[i].id;
            d.output_fn = report;
            d.output_ctx = out;
            d.log_fn = discard;
            switch (d.modulation) {
                case FSK_PULSE_PCM:
                case OOK_PULSE_PCM: pulse_slicer_pcm(p, &d); break;
                case OOK_PULSE_PPM: pulse_slicer_ppm(p, &d); break;
                case FSK_PULSE_PWM:
                case OOK_PULSE_PWM: pulse_slicer_pwm(p, &d); break;
                case FSK_PULSE_MANCHESTER_ZEROBIT:
                case OOK_PULSE_MANCHESTER_ZEROBIT: pulse_slicer_manchester_zerobit(p, &d); break;
                case OOK_PULSE_PIWM_RAW: pulse_slicer_piwm_raw(p, &d); break;
                case OOK_PULSE_PIWM_DC: pulse_slicer_piwm_dc(p, &d); break;
                case OOK_PULSE_DMC: pulse_slicer_dmc(p, &d); break;
                case OOK_PULSE_PWM_OSV1: pulse_slicer_osv1(p, &d); break;
                case OOK_PULSE_NRZS: pulse_slicer_nrzs(p, &d); break;
                case OOK_PULSE_RZI: pulse_slicer_rzi(p, &d); break;
            }
        }
    }
}

static void flush(int32_t *s, int fsk, result_t *out) {
    int n = s[0];
    s[0] = 0;
    if (n < 12) return;
    pulse_data_t p = {.sample_rate = 1000000};
    for (int i = 1; i <= n; i += 2) {
        int k = p.num_pulses++;
        p.pulse[k] = s[i];
        p.gap[k] = i < n ? s[i+1] : 100000;
    }
    // Slicers handle the final pair even without a reset gap.
    run(&p, fsk, out);
}

char *mrf_feed(int32_t *s, const uint8_t *packet, int length, int fsk) {
    result_t out = {0};
    if (!packet) flush(s, fsk, &out);
    else for (int i = 4; i+1 < length; i += 2) {
        int width = packet[i] | ((packet[i+1] & 127) << 8);
        int high = packet[i+1] >> 7;
        if (!width) continue;
        if (width >= 25000) {
            if (!high && (s[0] & 1)) { ++s[0]; s[s[0]] = 100000; }
            flush(s, fsk, &out);
            continue;
        }
        if (!s[0] && !high) continue;
        if (high == (s[0] & 1)) {
            // A missing edge cannot be recovered. Never join across it.
            s[0] = 0;
            if (!high) continue;
        }
        ++s[0];
        s[s[0]] = width;
        if (s[0] == MRF_WORDS - 1) flush(s, fsk, &out);
    }
    return out.lines;
}
