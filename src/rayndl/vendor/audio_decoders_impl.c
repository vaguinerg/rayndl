/* audio_decoders_impl.c — rayndl's uniform streaming decoder shim.
 *
 * One translation unit vendoring the single-header decoders used by
 * raylib's raudio module, each keeping its own license header:
 *   dr_wav.h / dr_mp3.h / dr_flac.h  (dr_libs by David Reid,
 *                                     public domain / MIT No Attribution)
 *   stb_vorbis.c                     (Sean Barrett, public domain / MIT)
 *   jar_xm.h                         (libxm repackaged, WTFPL)
 *   jar_mod.h                        (jar_mod, see its header)
 * Files copied verbatim from raylib 5.5 src/external/.
 *
 * The shim exposes one small API to audio.nim so Nim never has to bind
 * the (large, version-sensitive) decoder structs:
 *   rayndl_dec_open/read/seek/close  incremental decode to float32
 *   rayndl_dec_all                   decode a whole file to float32
 * Decoders keep referencing the input bytes, so the shim owns a copy.
 * XM/MOD render at 48000 Hz stereo (like raudio at a 48 kHz device).
 */

#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#define DR_WAV_IMPLEMENTATION
#include "dr_wav.h"
#define DR_MP3_IMPLEMENTATION
#include "dr_mp3.h"
#define DR_FLAC_IMPLEMENTATION
#include "dr_flac.h"
#include "stb_vorbis.c"
#define JAR_XM_IMPLEMENTATION
#include "jar_xm.h"
#define JAR_MOD_IMPLEMENTATION
#include "jar_mod.h"

enum { DEC_WAV, DEC_MP3, DEC_FLAC, DEC_OGG, DEC_XM, DEC_MOD };

typedef struct rayndl_dec {
    int type;
    int channels;
    int sample_rate;
    uint64_t total_frames; /* 0 = unknown */
    uint64_t pos;          /* frames decoded since open/seek (xm/mod) */
    unsigned char *data;   /* owned copy of the input bytes */
    size_t data_size;
    union {
        drwav wav;
        drmp3 mp3;
        drflac *flac;
        stb_vorbis *vorbis;
        jar_xm_context_t *xm;
        jar_mod_context_t *mod;
    } u;
} rayndl_dec;

static int dec_type_for_ext(const char *ext) {
    if (!ext) return -1;
    if (ext[0] == '.') ext++;
    char e[8];
    size_t n = strlen(ext);
    if (n >= sizeof(e)) return -1;
    for (size_t i = 0; i < n; i++) {
        char c = ext[i];
        e[i] = (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
    }
    e[n] = 0;
    if (!strcmp(e, "wav")) return DEC_WAV;
    if (!strcmp(e, "mp3")) return DEC_MP3;
    if (!strcmp(e, "flac")) return DEC_FLAC;
    if (!strcmp(e, "ogg")) return DEC_OGG;
    if (!strcmp(e, "xm")) return DEC_XM;
    if (!strcmp(e, "mod")) return DEC_MOD;
    return -1;
}

rayndl_dec *rayndl_dec_open(const char *ext, const void *data, size_t size,
                            int *channels, int *sample_rate,
                            uint64_t *total_frames) {
    int type = dec_type_for_ext(ext);
    if (type < 0 || !data || size == 0) return NULL;
    rayndl_dec *d = (rayndl_dec *)calloc(1, sizeof(rayndl_dec));
    if (!d) return NULL;
    d->type = type;
    d->data = (unsigned char *)malloc(size);
    if (!d->data) { free(d); return NULL; }
    memcpy(d->data, data, size);
    d->data_size = size;

    int ok = 0;
    switch (type) {
    case DEC_WAV:
        ok = drwav_init_memory(&d->u.wav, d->data, size, NULL);
        if (ok) {
            d->channels = (int)d->u.wav.channels;
            d->sample_rate = (int)d->u.wav.sampleRate;
            d->total_frames = d->u.wav.totalPCMFrameCount;
        }
        break;
    case DEC_MP3:
        ok = drmp3_init_memory(&d->u.mp3, d->data, size, NULL);
        if (ok) {
            d->channels = (int)d->u.mp3.channels;
            d->sample_rate = (int)d->u.mp3.sampleRate;
            d->total_frames = drmp3_get_pcm_frame_count(&d->u.mp3);
            drmp3_seek_to_pcm_frame(&d->u.mp3, 0);
        }
        break;
    case DEC_FLAC:
        d->u.flac = drflac_open_memory(d->data, size, NULL);
        ok = d->u.flac != NULL;
        if (ok) {
            d->channels = (int)d->u.flac->channels;
            d->sample_rate = (int)d->u.flac->sampleRate;
            d->total_frames = d->u.flac->totalPCMFrameCount;
        }
        break;
    case DEC_OGG: {
        int err = 0;
        d->u.vorbis = stb_vorbis_open_memory(d->data, (int)size, &err, NULL);
        ok = d->u.vorbis != NULL;
        if (ok) {
            stb_vorbis_info info = stb_vorbis_get_info(d->u.vorbis);
            d->channels = info.channels;
            d->sample_rate = (int)info.sample_rate;
            d->total_frames = stb_vorbis_stream_length_in_samples(d->u.vorbis);
        }
        break;
    }
    case DEC_XM: {
        int r = jar_xm_create_context_safe(&d->u.xm, (const char *)d->data,
                                           size, 48000);
        ok = (r == 0 && d->u.xm != NULL);
        if (ok) {
            jar_xm_set_max_loop_count(d->u.xm, 0); /* infinite, we count */
            d->channels = 2;
            d->sample_rate = 48000;
            d->total_frames = jar_xm_get_remaining_samples(d->u.xm);
            jar_xm_reset(d->u.xm);
        }
        break;
    }
    case DEC_MOD:
        d->u.mod = (jar_mod_context_t *)calloc(1, sizeof(jar_mod_context_t));
        if (d->u.mod) {
            jar_mod_init(d->u.mod);
            jar_mod_setcfg(d->u.mod, 48000, 16, 1, 1, 1);
            d->u.mod->modfile = d->data;
            d->u.mod->modfilesize = (unsigned long)size;
            ok = jar_mod_load(d->u.mod, d->data, (int)size);
            if (ok) {
                d->channels = 2;
                d->sample_rate = 48000;
                d->total_frames = jar_mod_max_samples(d->u.mod);
            }
        }
        break;
    }
    if (!ok || d->channels <= 0 || d->sample_rate <= 0) {
        /* best-effort cleanup without double-freeing d->data */
        if (type == DEC_FLAC && d->u.flac) drflac_close(d->u.flac);
        if (type == DEC_OGG && d->u.vorbis) stb_vorbis_close(d->u.vorbis);
        if (type == DEC_XM && d->u.xm) jar_xm_free_context(d->u.xm);
        if (type == DEC_MOD && d->u.mod) { d->u.mod->modfile = NULL; jar_mod_unload(d->u.mod); free(d->u.mod); }
        free(d->data);
        free(d);
        return NULL;
    }
    if (channels) *channels = d->channels;
    if (sample_rate) *sample_rate = d->sample_rate;
    if (total_frames) *total_frames = d->total_frames;
    return d;
}

/* Decode up to `frames` interleaved float32 frames; returns frames read
 * (0 at end of stream). */
uint64_t rayndl_dec_read(rayndl_dec *d, float *out, uint64_t frames) {
    if (!d || !out || frames == 0) return 0;
    uint64_t got = 0;
    switch (d->type) {
    case DEC_WAV:
        got = drwav_read_pcm_frames_f32(&d->u.wav, frames, out);
        break;
    case DEC_MP3:
        got = drmp3_read_pcm_frames_f32(&d->u.mp3, frames, out);
        break;
    case DEC_FLAC:
        got = drflac_read_pcm_frames_f32(d->u.flac, frames, out);
        break;
    case DEC_OGG: {
        int n = stb_vorbis_get_samples_float_interleaved(
            d->u.vorbis, d->channels, out, (int)(frames * (uint64_t)d->channels));
        got = n > 0 ? (uint64_t)n : 0;
        break;
    }
    case DEC_XM: {
        uint64_t left = d->total_frames > d->pos ? d->total_frames - d->pos : 0;
        got = frames < left ? frames : left;
        if (got) jar_xm_generate_samples(d->u.xm, out, (size_t)got);
        break;
    }
    case DEC_MOD: {
        uint64_t left = d->total_frames > d->pos ? d->total_frames - d->pos : 0;
        got = frames < left ? frames : left;
        /* jar_mod renders int16 stereo; convert in chunks */
        uint64_t done = 0;
        short buf[2048 * 2];
        while (done < got) {
            uint64_t chunk = got - done;
            if (chunk > 2048) chunk = 2048;
            jar_mod_fillbuffer(d->u.mod, buf, (unsigned long)chunk, NULL);
            for (uint64_t i = 0; i < chunk * 2; i++)
                out[done * 2 + i] = buf[i] / 32768.0f;
            done += chunk;
        }
        break;
    }
    }
    d->pos += got;
    return got;
}

int rayndl_dec_seek(rayndl_dec *d, uint64_t frame) {
    if (!d) return 0;
    int ok = 0;
    switch (d->type) {
    case DEC_WAV: ok = drwav_seek_to_pcm_frame(&d->u.wav, frame); break;
    case DEC_MP3: ok = drmp3_seek_to_pcm_frame(&d->u.mp3, frame); break;
    case DEC_FLAC: ok = drflac_seek_to_pcm_frame(d->u.flac, frame); break;
    case DEC_OGG: ok = stb_vorbis_seek(d->u.vorbis, (unsigned int)frame); break;
    case DEC_XM:
    case DEC_MOD: {
        /* tracker formats: restart and render-discard up to the frame */
        if (d->type == DEC_XM) jar_xm_reset(d->u.xm);
        else jar_mod_seek_start(d->u.mod);
        d->pos = 0;
        float buf[4096 * 2];
        uint64_t left = frame;
        while (left > 0) {
            uint64_t chunk = left > 4096 ? 4096 : left;
            uint64_t got = rayndl_dec_read(d, buf, chunk);
            if (got == 0) break;
            left -= got;
        }
        ok = 1;
        break;
    }
    }
    if (ok && d->type != DEC_XM && d->type != DEC_MOD) d->pos = frame;
    return ok;
}

void rayndl_dec_close(rayndl_dec *d) {
    if (!d) return;
    switch (d->type) {
    case DEC_WAV: drwav_uninit(&d->u.wav); break;
    case DEC_MP3: drmp3_uninit(&d->u.mp3); break;
    case DEC_FLAC: drflac_close(d->u.flac); break;
    case DEC_OGG: stb_vorbis_close(d->u.vorbis); break;
    case DEC_XM: jar_xm_free_context(d->u.xm); break;
    case DEC_MOD:
        d->u.mod->modfile = NULL; /* we own d->data */
        jar_mod_unload(d->u.mod);
        free(d->u.mod);
        break;
    }
    free(d->data);
    free(d);
}

/* Decode a whole file; malloc'd interleaved float32, free with
 * rayndl_dec_free(). Returns NULL on failure. */
float *rayndl_dec_all(const char *ext, const void *data, size_t size,
                      int *channels, int *sample_rate,
                      uint64_t *total_frames) {
    rayndl_dec *d = rayndl_dec_open(ext, data, size, channels, sample_rate,
                                    total_frames);
    if (!d) return NULL;
    uint64_t cap = d->total_frames ? d->total_frames : 48000;
    float *buf = (float *)malloc((size_t)cap * d->channels * sizeof(float));
    if (!buf) { rayndl_dec_close(d); return NULL; }
    uint64_t frames = 0;
    for (;;) {
        if (frames == cap) {
            cap *= 2;
            float *nb = (float *)realloc(buf, (size_t)cap * d->channels * sizeof(float));
            if (!nb) { free(buf); rayndl_dec_close(d); return NULL; }
            buf = nb;
        }
        uint64_t got = rayndl_dec_read(d, buf + frames * d->channels, cap - frames);
        if (got == 0) break;
        frames += got;
    }
    rayndl_dec_close(d);
    if (total_frames) *total_frames = frames;
    return buf;
}

void rayndl_dec_free(void *p) { free(p); }
