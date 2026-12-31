/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/* The two things Orby asks of sherpa-onnx, without its large configuration structures reaching Vala */

#pragma once

#include <glib.h>

typedef struct OrbyKws OrbyKws;
typedef struct OrbyTts OrbyTts;

/* The wake word spotter over the model in dir; NULL when it cannot be loaded */
OrbyKws *orby_kws_new (const char *dir, const char *keywords);
/* Takes 16 kHz mono samples; returns the label of the phrase just heard (to be freed), or NULL */
char *orby_kws_feed (OrbyKws *kws, const float *samples, int n);
void orby_kws_free (OrbyKws *kws);

/* The Kokoro voice over the model in dir; NULL when it cannot be loaded */
OrbyTts *orby_tts_new (const char *dir);
/* Speaks phonemes (IPA code points); returns mono samples to be freed with g_free */
float *orby_tts_speak (OrbyTts *tts, const gint32 *phonemes, int n_phonemes, int speaker, double speed,
                       int *n_samples, int *rate);
void orby_tts_free (OrbyTts *tts);
