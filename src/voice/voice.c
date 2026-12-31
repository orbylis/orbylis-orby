/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

#include <string.h>
#include <sherpa-onnx/c-api/c-api.h>
#include "voice.h"

struct OrbyKws {
    const SherpaOnnxKeywordSpotter *spotter;
    const SherpaOnnxOnlineStream *stream;
};

struct OrbyTts {
    const SherpaOnnxOfflineTts *tts;
};

static char *
model_file (const char *dir, const char *name)
{
    return g_build_filename (dir, name, NULL);
}

static gboolean
all_there (char **paths, int n)
{
    for (int i = 0; i < n; i++)
        if (!g_file_test (paths[i], G_FILE_TEST_IS_REGULAR))
            return FALSE;
    return TRUE;
}

OrbyKws *
orby_kws_new (const char *dir, const char *keywords)
{
    char *paths[4] = {
        model_file (dir, "encoder-epoch-12-avg-2-chunk-16-left-64.onnx"),
        model_file (dir, "decoder-epoch-12-avg-2-chunk-16-left-64.onnx"),
        model_file (dir, "joiner-epoch-12-avg-2-chunk-16-left-64.onnx"),
        model_file (dir, "tokens.txt"),
    };
    OrbyKws *kws = NULL;

    if (all_there (paths, 4)) {
        SherpaOnnxKeywordSpotterConfig config;
        memset (&config, 0, sizeof config);
        config.feat_config.sample_rate = 16000;
        config.feat_config.feature_dim = 80;
        config.model_config.transducer.encoder = paths[0];
        config.model_config.transducer.decoder = paths[1];
        config.model_config.transducer.joiner = paths[2];
        config.model_config.tokens = paths[3];
        config.model_config.num_threads = 1;
        config.model_config.provider = "cpu";
        config.max_active_paths = 4;
        config.num_trailing_blanks = 1;
        /* As measured in docs/spike-hey-orby.md */
        config.keywords_score = 1.5f;
        config.keywords_threshold = 0.2f;
        config.keywords_buf = keywords;
        config.keywords_buf_size = (int32_t) strlen (keywords);

        const SherpaOnnxKeywordSpotter *spotter = SherpaOnnxCreateKeywordSpotter (&config);
        if (spotter != NULL) {
            kws = g_new0 (OrbyKws, 1);
            kws->spotter = spotter;
            kws->stream = SherpaOnnxCreateKeywordStream (spotter);
        }
    }

    for (int i = 0; i < 4; i++)
        g_free (paths[i]);
    return kws;
}

char *
orby_kws_feed (OrbyKws *kws, const float *samples, int n)
{
    char *heard = NULL;

    SherpaOnnxOnlineStreamAcceptWaveform (kws->stream, 16000, samples, n);
    while (SherpaOnnxIsKeywordStreamReady (kws->spotter, kws->stream)) {
        SherpaOnnxDecodeKeywordStream (kws->spotter, kws->stream);
        const SherpaOnnxKeywordResult *result = SherpaOnnxGetKeywordResult (kws->spotter, kws->stream);
        if (result != NULL && result->keyword != NULL && result->keyword[0] != '\0') {
            g_free (heard);
            heard = g_strdup (result->keyword);
            SherpaOnnxResetKeywordStream (kws->spotter, kws->stream);
        }
        if (result != NULL)
            SherpaOnnxDestroyKeywordResult (result);
    }
    return heard;
}

void
orby_kws_free (OrbyKws *kws)
{
    if (kws == NULL)
        return;
    SherpaOnnxDestroyOnlineStream (kws->stream);
    SherpaOnnxDestroyKeywordSpotter (kws->spotter);
    g_free (kws);
}

OrbyTts *
orby_tts_new (const char *dir)
{
    char *paths[3] = {
        model_file (dir, "model.int8.onnx"),
        model_file (dir, "voices.bin"),
        model_file (dir, "tokens.txt"),
    };
    OrbyTts *voice = NULL;

    if (all_there (paths, 3)) {
        SherpaOnnxOfflineTtsConfig config;
        memset (&config, 0, sizeof config);
        config.model.kokoro.model = paths[0];
        config.model.kokoro.voices = paths[1];
        config.model.kokoro.tokens = paths[2];
        config.model.num_threads = 4;
        config.model.provider = "cpu";

        const SherpaOnnxOfflineTts *tts = SherpaOnnxCreateOfflineTts (&config);
        if (tts != NULL) {
            voice = g_new0 (OrbyTts, 1);
            voice->tts = tts;
        }
    }

    for (int i = 0; i < 3; i++)
        g_free (paths[i]);
    return voice;
}

float *
orby_tts_speak (OrbyTts *tts, const gint32 *phonemes, int n_phonemes, int speaker, double speed,
                int *n_samples, int *rate)
{
    *n_samples = 0;
    *rate = 0;
    if (n_phonemes == 0)
        return NULL;

    int32_t length = n_phonemes;
    SherpaOnnxGenerationConfig generation;
    memset (&generation, 0, sizeof generation);
    generation.sid = speaker;
    generation.speed = (float) speed;
    generation.silence_scale = 0.2f;
    generation.phoneme_codepoints = phonemes;
    generation.phoneme_codepoints_lens = &length;
    generation.phoneme_codepoints_num_sentences = 1;

    const SherpaOnnxGeneratedAudio *audio =
        SherpaOnnxOfflineTtsGenerateWithConfig (tts->tts, "", &generation, NULL, NULL);
    if (audio == NULL)
        return NULL;
    float *samples = g_memdup2 (audio->samples, (gsize) audio->n * sizeof (float));
    *n_samples = audio->n;
    *rate = audio->sample_rate;
    SherpaOnnxDestroyOfflineTtsGeneratedAudio (audio);
    return samples;
}

void
orby_tts_free (OrbyTts *tts)
{
    if (tts == NULL)
        return;
    SherpaOnnxDestroyOfflineTts (tts->tts);
    g_free (tts);
}
