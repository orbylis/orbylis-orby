# Spike: sherpa-onnx and "Hey Orby" (31 December 2026)

## Verdict
Go on with sherpa-onnx. The keyword spotter takes "Hey Orby" as text and rarely wakes by mistake. How often it misses a
real person is **not yet known**: everything below is synthetic speech.

## Package
`packages/specs/orbylis-sherpa-onnx` builds sherpa-onnx 2.0.4 against Fedora's ONNX Runtime 1.26.0 into `sherpa-onnx`,
`-devel` and `-tools`, in the `base` lane. Built and installed in a Fedora 45 container.
Not tried: a build through `local-build.sh` or CI, and aarch64.

## Detection
Model: `sherpa-onnx-kws-zipformer-gigaspeech-3.3M` with two spellings, "HEY ORBY" and "HEY ORBIE".
Audio: 99 wake phrases from 11 Kokoro voices at three speeds (alone, before a question, before "take dictation"), the
same with white noise 10 dB and 5 dB under the voice, 132 near misses ("Hey Abby", "orbit"), and 17.6 minutes of talk.

int8 model:

| score, threshold | clean | 10 dB | 5 dB | near misses | false wakes in talk |
|---|---|---|---|---|---|
| 1.0, 0.25 | 84/99 | 61/99 | 42/99 | 1/132 | 0 |
| 1.5, 0.2 | 87/99 | 64/99 | 46/99 | 2/132 | 1 |
| 2.0, 0.1 | 85/99 | 65/99 | 49/99 | 2/132 | 2 |

At 1.5, 0.2:

| variant | clean | 10 dB | 5 dB | near misses | false wakes in talk |
|---|---|---|---|---|---|
| full-precision model | 86/99 | 66/99 | 48/99 | 1/132 | 0 |
| five spellings (adds "HEY OR BE", "HEY ORBEY", "A ORBY") | 94/99 | 76/99 | 58/99 | 8/132 | 19 |

- **Use the full-precision model** with two spellings: fewer false wakes, about 1% of one core (Core Ultra 7 270K Plus).
- Extra spellings buy hits with far too many false wakes.
- Misses cluster in some voices (6 of 9 caught at worst, 9 of 9 at best), so real voices will vary too.
- The near-miss false wakes at these settings were "Hey, or be quiet".
- 17.6 minutes is too little to quote a false-wake rate per hour. Synthetic noise is not a room with a TV.

## Speaking
sherpa-onnx 2.0 removed its built-in phonemizer (espeak-ng), and the Kokoro download has no word list. **Orby has to
turn text into phonemes itself** and pass them in. The spike did this with Fedora's `espeak-ng --ipa`, which needs no
new download; how good it sounds has not been judged by ear. Espeak's stress and vowels are not exactly what Kokoro
was trained on.

With the int8 Kokoro model on CPU: 1.8 s of speech takes 1.0 s, 8.6 s takes 4.0 s, loading takes 0.5 s. Orby should
keep the model loaded and speak sentence by sentence.

## Also learned
- The command-line spotter prints results away from their file names when given several files. Test one file a run.

## Still to do: real audio
Run `.build/orby-spike/record.sh`. It records 20 "Hey Orby" clips and 5 minutes of other sound, keeps them in that
folder, and prints hits and false wakes. The script's recording has not been run (it would have used your microphone).
It needs the `orby-spike` container.

If real hits are poor, try a lower threshold, then a model trained for the phrase (openWakeWord, the plan's fallback).
A second check after waking (does the transcript start with "Hey Orby"?) would let the threshold go lower.

## Since
Orby uses the full-precision model with two spellings, score 1.5 and threshold 0.2 (`src/voice/voice.c`). Real speech is
still not measured.
