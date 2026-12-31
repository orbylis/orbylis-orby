/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * Speaks an answer, sentence by sentence, with a Kokoro voice on this computer. espeak-ng turns the words into
 * sounds; without the voice models, or when the person picks it, speech-dispatcher's system voice speaks instead.
 */
class Orby.Speaker : Object {
    public const string SYSTEM = "system";

    public struct Voice {
        public string id;
        public string name;
    }

    /* The voices of the Kokoro model, in the order it numbers them */
    public static Voice[] voices () {
        return {
            { "af", _("Kokoro (US, female)") }, { "af_bella", _("Bella (US, female)") },
            { "af_nicole", _("Nicole (US, female)") }, { "af_sarah", _("Sarah (US, female)") },
            { "af_sky", _("Sky (US, female)") }, { "am_adam", _("Adam (US, male)") },
            { "am_michael", _("Michael (US, male)") }, { "bf_emma", _("Emma (UK, female)") },
            { "bf_isabella", _("Isabella (UK, female)") }, { "bm_george", _("George (UK, male)") },
            { "bm_lewis", _("Lewis (UK, male)") }
        };
    }

    private Sherpa.Tts? tts = null;
    private Player player = new Player ();
    private Subprocess? system = null;
    private int said = 0;

    public bool speaking { get; private set; default = false; }
    /** How loud what is being said now is, from 0 to 1 */
    public signal void level (double value);

    /* The words as they are to be heard: without Markdown, addresses or symbols a voice would spell out */
    public static string plain (string text) {
        try {
            var out_ = new Regex ("```.*?```", RegexCompileFlags.DOTALL).replace (text, -1, 0, " ");
            out_ = new Regex ("\\[([^\\]]*)\\]\\([^)]*\\)").replace (out_, -1, 0, "\\1");
            out_ = new Regex ("https?://\\S+").replace (out_, -1, 0, " ");
            out_ = new Regex ("^\\s*([-*•]|#{1,6})\\s+", RegexCompileFlags.MULTILINE).replace (out_, -1, 0, "");
            out_ = new Regex ("[*_`#|>]+").replace (out_, -1, 0, "");
            return out_.strip ();
        } catch (RegexError e) {
            error ("%s", e.message);
        }
    }

    public static string[] sentences (string text) {
        string[] parts = {};
        try {
            foreach (var part in new Regex ("(?<=[.!?…])\\s+|\\n+").split (text)) {
                if (part.strip () != "") parts += part.strip ();
            }
        } catch (RegexError e) {
            error ("%s", e.message);
        }
        return parts;
    }

    private static int number (string voice) {
        var all = voices ();
        for (var i = 0; i < all.length; i++) {
            if (all[i].id == voice) return i;
        }
        return 1;
    }

    private static async int32[] phonemes (string sentence, bool british, Cancellable? cancel) throws Error {
        var espeak = new Subprocess (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE, "espeak-ng", "-q",
                                     "--ipa", "-v", british ? "en-gb" : "en-us", "--stdin");
        string? ipa;
        yield espeak.communicate_utf8_async (sentence + "\n", cancel, out ipa, null);
        var line = new StringBuilder ();
        foreach (var piece in (ipa ?? "").split ("\n")) {
            if (piece.strip () == "") continue;
            if (line.len > 0) line.append (", ");
            line.append (piece.strip ());
        }
        line.append (sentence.has_suffix ("?") ? "?" : sentence.has_suffix ("!") ? "!" : ".");
        int32[] codes = {};
        int at = 0;
        unichar c;
        while (line.str.get_next_char (ref at, out c)) {
            // espeak's joiner is not a sound
            if (c != 0x200D) codes += (int32) c;
        }
        return codes;
    }

    /** Says the text, and returns when it has been said or stop () was called */
    public async void say (string text, string voice, double speed, double volume) {
        stop ();
        var mine = ++said;
        var words = plain (text);
        if (words == "") return;
        speaking = true;
        if (voice != SYSTEM && tts == null && FileUtils.test (VoiceModels.speech_dir (), FileTest.IS_DIR)) {
            var dir = VoiceModels.speech_dir ();
            SourceFunc loaded = say.callback;
            new Thread<bool> ("voice", () => {
                tts = Sherpa.Tts.load (dir);
                Idle.add ((owned) loaded);
                return true;
            });
            yield;
        }
        if (mine != said) return;
        if (voice == SYSTEM || tts == null) {
            yield say_with_system (words, speed, volume);
        } else {
            foreach (var sentence in sentences (words)) {
                try {
                    var codes = yield phonemes (sentence, voice.has_prefix ("b"), null);
                    if (mine != said) return;
                    float[]? samples = null;
                    int rate = 0;
                    var id = number (voice);
                    SourceFunc made = say.callback;
                    new Thread<bool> ("speech", () => {
                        int n;
                        float* raw = tts.speak (codes, id, speed, out n, out rate);
                        if (raw != null) {
                            var copy = new float[n];
                            Memory.copy (copy, raw, n * sizeof (float));
                            free (raw);
                            samples = (owned) copy;
                        }
                        Idle.add ((owned) made);
                        return true;
                    });
                    yield;
                    if (mine != said) return;
                    if (samples == null) continue;
                    var meter = follow (samples, rate);
                    yield player.play (samples, rate, volume);
                    if (meter != 0) Source.remove (meter);
                    if (mine != said) return;
                } catch (Error e) {
                    warning ("Could not speak: %s", e.message);
                    yield say_with_system (words, speed, volume);
                    break;
                }
            }
        }
        if (mine == said) speaking = false;
    }

    // Reports the loudness of what is being played, for the overlay
    private uint follow (float[] samples, int rate) {
        var copy = samples;
        var started = get_monotonic_time ();
        return Timeout.add (40, () => {
            var at = (int) ((get_monotonic_time () - started) * rate / 1000000);
            double sum = 0;
            var n = 0;
            for (var i = at; i >= 0 && i < copy.length && n < rate / 25; i++, n++) sum += (double) copy[i] * copy[i];
            level (n > 0 ? double.min (1.0, Math.sqrt (sum / n) * 5) : 0);
            return Source.CONTINUE;
        });
    }

    private async void say_with_system (string words, double speed, double volume) {
        try {
            system = new Subprocess (SubprocessFlags.NONE, "spd-say", "--wait",
                                     "--rate", ((int) ((speed - 1) * 100).clamp (-100, 100)).to_string (),
                                     "--volume", ((int) ((volume - 1) * 100).clamp (-100, 100)).to_string (),
                                     "--", words);
            yield system.wait_async ();
        } catch (Error e) {
            warning ("Could not speak: %s", e.message);
        }
        system = null;
    }

    public void stop () {
        said++;
        player.stop ();
        if (system != null) {
            system.force_exit ();
            system = null;
            // What the server still has queued goes too
            try {
                new Subprocess (SubprocessFlags.NONE, "spd-say", "--cancel");
            } catch (Error e) {
                debug ("%s", e.message);
            }
        }
        speaking = false;
    }
}
