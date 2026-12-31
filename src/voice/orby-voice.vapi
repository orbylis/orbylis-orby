[CCode (cheader_filename = "voice.h")]
namespace Orby.Sherpa {
    [Compact]
    [CCode (cname = "OrbyKws", free_function = "orby_kws_free", cprefix = "orby_kws_")]
    public class Kws {
        [CCode (cname = "orby_kws_new")]
        public static Kws? load (string dir, string keywords);
        public string? feed (float[] samples);
    }

    [Compact]
    [CCode (cname = "OrbyTts", free_function = "orby_tts_free", cprefix = "orby_tts_")]
    public class Tts {
        [CCode (cname = "orby_tts_new")]
        public static Tts? load (string dir);
        /* The samples are the caller's to free */
        public float* speak ([CCode (array_length_type = "int")] int32[] phonemes, int speaker, double speed,
                             out int n_samples, out int rate);
    }
}
