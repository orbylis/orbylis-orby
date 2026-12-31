/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * The speech models Orby runs itself: the wake word spotter and the Kokoro voices. They are not in the image; they are
 * fetched when voice is set up, from the sherpa-onnx releases, and checked against the sums below.
 */
namespace Orby.VoiceModels {
    private const string RELEASES = "https://github.com/k2-fsa/sherpa-onnx/releases/download/";

    public struct Model {
        public string folder;
        public string url;
        public string sha256;
        public int64 bytes;
    }

    private Model wake () {
        return { "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01",
                 RELEASES + "kws-models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2",
                 "f170013b4716e41b62b9bfd809687c207cef798ef9bc6534d524e17af9b6561a", 17626723 };
    }

    private Model speech () {
        return { "kokoro-int8-en-v0_19",
                 RELEASES + "tts-models/kokoro-int8-en-v0_19.tar.bz2",
                 "c9f0dd393615805b0bab050c340834d5e684e732aec91c0e860cd30e982c08bd", 103248205 };
    }

    public string root () {
        return Environment.get_variable ("ORBY_VOICE_DIR")
            ?? Path.build_filename (Environment.get_user_data_dir (), "orbylis-orby", "voice");
    }

    public string wake_dir () {
        return Path.build_filename (root (), wake ().folder);
    }

    public string speech_dir () {
        return Path.build_filename (root (), speech ().folder);
    }

    public bool installed () {
        return FileUtils.test (Path.build_filename (wake_dir (), "tokens.txt"), FileTest.EXISTS)
            && FileUtils.test (Path.build_filename (speech_dir (), "voices.bin"), FileTest.EXISTS);
    }

    public int64 download_bytes () {
        return wake ().bytes + speech ().bytes;
    }

    public delegate void Progress (double fraction);

    /** Fetches what is missing. Nothing is put in place before its sum is right. */
    public async void download (Progress progress, Cancellable? cancel = null) throws Error {
        var session = new Soup.Session () { timeout = 60, user_agent = "orbylis-orby" };
        int64 done = 0;
        DirUtils.create_with_parents (root (), 0700);
        foreach (var model in new Model[] { wake (), speech () }) {
            var into = Path.build_filename (root (), model.folder);
            if (FileUtils.test (into, FileTest.IS_DIR)) {
                done += model.bytes;
                continue;
            }
            var archive = File.new_for_path (into + ".tar.bz2.part");
            var message = new Soup.Message ("GET", model.url);
            var stream = yield session.send_async (message, Priority.DEFAULT, cancel);
            if (message.status_code != 200) throw new IOError.FAILED ("%s answered %u", model.url, message.status_code);
            var file = yield archive.replace_async (null, false, FileCreateFlags.PRIVATE, Priority.DEFAULT, cancel);
            var sum = new Checksum (ChecksumType.SHA256);
            while (true) {
                var piece = yield stream.read_bytes_async (1 << 16, Priority.DEFAULT, cancel);
                if (piece.length == 0) break;
                sum.update (piece.get_data (), piece.length);
                yield file.write_all_async (piece.get_data (), Priority.DEFAULT, cancel, null);
                done += piece.length;
                progress (double.min (1.0, (double) done / download_bytes ()));
            }
            yield file.close_async ();
            if (sum.get_string () != model.sha256) {
                yield archive.delete_async ();
                throw new IOError.FAILED (_("The download of the speech models was damaged. Try again."));
            }
            // Unpacked beside the others, then moved into place in one step
            var unpack = into + ".unpack";
            DirUtils.create_with_parents (unpack, 0700);
            var tar = new Subprocess (SubprocessFlags.NONE, "tar", "-xjf", archive.get_path (), "-C", unpack,
                                      "--no-same-owner");
            yield tar.wait_check_async (cancel);
            if (FileUtils.rename (Path.build_filename (unpack, model.folder), into) != 0) {
                throw new IOError.FAILED ("Could not put %s in place", model.folder);
            }
            DirUtils.remove (unpack);
            yield archive.delete_async ();
        }
        progress (1.0);
    }
}
