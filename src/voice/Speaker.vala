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

    private const string[] STATES = {
        "AL", "Alabama", "AK", "Alaska", "AZ", "Arizona", "AR", "Arkansas", "CA", "California", "CO", "Colorado",
        "CT", "Connecticut", "DE", "Delaware", "FL", "Florida", "GA", "Georgia", "HI", "Hawaii", "ID", "Idaho",
        "IL", "Illinois", "IN", "Indiana", "IA", "Iowa", "KS", "Kansas", "KY", "Kentucky", "LA", "Louisiana",
        "ME", "Maine", "MD", "Maryland", "MA", "Massachusetts", "MI", "Michigan", "MN", "Minnesota",
        "MS", "Mississippi", "MO", "Missouri", "MT", "Montana", "NE", "Nebraska", "NV", "Nevada",
        "NH", "New Hampshire", "NJ", "New Jersey", "NM", "New Mexico", "NY", "New York", "NC", "North Carolina",
        "ND", "North Dakota", "OH", "Ohio", "OK", "Oklahoma", "OR", "Oregon", "PA", "Pennsylvania",
        "RI", "Rhode Island", "SC", "South Carolina", "SD", "South Dakota", "TN", "Tennessee", "TX", "Texas",
        "UT", "Utah", "VT", "Vermont", "VA", "Virginia", "WA", "Washington", "WV", "West Virginia",
        "WI", "Wisconsin", "WY", "Wyoming"
    };

    private static string state (string code) {
        for (var i = 0; i < STATES.length; i += 2) {
            if (STATES[i] == code) return STATES[i + 1];
        }
        return code;
    }

    private const string[] MONTHS = {
        "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
        "November", "December"
    };

    private static string ordinal (string day) {
        var n = int.parse (day);
        var end = n / 10 == 1 ? "th" : n % 10 == 1 ? "st" : n % 10 == 2 ? "nd" : n % 10 == 3 ? "rd" : "th";
        return n.to_string () + end;
    }

    // "Jan. 4" and "January 4-6" as an American says them: "January 4th", "January 4th to 6th"
    private static string ordinals (string text) throws RegexError {
        var day = "(3[01]|[12]\\d|0?[1-9])(?![\\p{L}\\p{N}:%]|[.,/]\\d)";
        var dates = new Regex ("\\b(January|February|March|April|May|June|July|August|September|October|November|December"
                               + "|(?:Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept|Sep|Oct|Nov|Dec)\\b\\.?)\\s+" + day
                               + "(?:\\s*[-–]\\s*" + day + ")?");
        return dates.replace_eval (text, -1, 0, 0, (match, result) => {
            var month = match.fetch (1);
            foreach (var full in MONTHS) {
                if (full.has_prefix (month.substring (0, 3))) month = full;
            }
            result.append (month).append (" ").append (ordinal (match.fetch (2)));
            var last = match.fetch (3);
            if (last != null && last != "") result.append (" to ").append (ordinal (last));
            return false;
        });
    }

    // Whether the person reads and hears US English
    public static bool in_us () {
        return Intl.get_language_names ()[0].has_prefix ("en_US");
    }

    /* The answer as it is shown: with dates written out where the person's English is American */
    public static string shown (string text, bool american = in_us ()) {
        try {
            return american ? ordinals (text) : text;
        } catch (RegexError e) {
            error ("%s", e.message);
        }
    }

    /* The words as they are to be heard */
    public static string aloud (string text, bool american = true) {
        try {
            var out_ = spoken (plain (text));
            if (american) out_ = ordinals (out_);
            return out_.strip ();
        } catch (RegexError e) {
            error ("%s", e.message);
        }
    }

    /*
     * Temperatures and places as a person says them: "57 degrees", without the scale unless the answer has both, and
     * "Hiram, Georgia". Only what follows a place name and a comma is read as a state.
     */
    private static string spoken (string text) throws RegexError {
        var degrees = new Regex ("(\\d+(?:\\.\\d+)?)\\s*(?:[°º]\\s*([FC])\\b|([℉℃])|degrees ([FC])\\b|[°º])");
        var fahrenheit = new Regex ("[°º]\\s*F\\b|℉|degrees F\\b|Fahrenheit").match (text);
        var celsius = new Regex ("[°º]\\s*C\\b|℃|degrees C\\b|Celsius").match (text);
        var out_ = degrees.replace_eval (text, -1, 0, 0, (match, result) => {
            var number = match.fetch (1);
            result.append (number).append (number == "1" ? " degree" : " degrees");
            if (fahrenheit && celsius) {
                var scale = "%s%s%s".printf (match.fetch (2) ?? "", match.fetch (3) ?? "", match.fetch (4) ?? "");
                if (scale == "F" || scale == "℉") result.append (" Fahrenheit");
                if (scale == "C" || scale == "℃") result.append (" Celsius");
            }
            return false;
        });
        // "Sure, OK" and the like are not places
        var places = new Regex ("\\b(?!(?:Yes|No|Sure|Okay|Well|So|Hi|Hello|Thanks|Great|Alright),)"
                                + "(\\p{Lu}[\\p{L}.'-]*), ([A-Z]{2})(?![\\p{L}\\p{N}'-])");
        return places.replace_eval (out_, -1, 0, 0, (match, result) => {
            result.append (match.fetch (1)).append (", ").append (state (match.fetch (2)));
            return false;
        });
    }

    /* The words without the marks of writing: Markdown, addresses or symbols a voice would spell out */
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
        var words = aloud (text, !voice.has_prefix ("b"));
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
