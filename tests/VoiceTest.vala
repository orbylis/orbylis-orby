/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Voice end to end with stand-ins for the microphone, the speakers, the dictation server and dictation itself

[DBus (name = "com.canonical.Myna.Dictation")]
public class FakeDictation : Object {
    public string state { get; set; default = "idle"; }
    internal int toggled = 0;
    public void toggle () throws DBusError, IOError {
        toggled++;
    }
}

[DBus (name = "org.mpris.MediaPlayer2.Player")]
public class FakeMusic : Object {
    internal int pauses = 0;
    internal int plays = 0;
    public string playback_status { owned get; set; default = "Playing"; }
    public HashTable<string, Variant> metadata {
        owned get { return new HashTable<string, Variant> (str_hash, str_equal); }
    }
    public void pause () throws DBusError, IOError {
        pauses++;
        playback_status = "Paused";
    }
    public void play () throws DBusError, IOError {
        plays++;
        playback_status = "Playing";
    }
}

[DBus (name = "org.orbylis.orby.Voice1")]
public class FakeOrby : Object {
    internal string actions = "";
    public void wake () throws DBusError, IOError {
        actions += "wake ";
    }

    public void standby () throws DBusError, IOError {
        actions += "standby ";
    }
}

static string work;
static string transcript;
static int recognitions = 0;

static async void settle (uint milliseconds) {
    Timeout.add (milliseconds, settle.callback);
    yield;
}

// Speech that the end-of-speech detector takes for speech: a little silence, a tone, then silence
static DataOutputStream wav (string name, int total) throws Error {
    const int RATE = 16000;
    var out_ = new DataOutputStream (File.new_for_path (Path.build_filename (work, name)).replace (null, false, FileCreateFlags.NONE));
    out_.byte_order = DataStreamByteOrder.LITTLE_ENDIAN;
    out_.put_string ("RIFF");
    out_.put_uint32 (36 + total * 2);
    out_.put_string ("WAVEfmt ");
    out_.put_uint32 (16);
    out_.put_uint16 (1);
    out_.put_uint16 (1);
    out_.put_uint32 (RATE);
    out_.put_uint32 (RATE * 2);
    out_.put_uint16 (2);
    out_.put_uint16 (16);
    out_.put_string ("data");
    out_.put_uint32 (total * 2);
    return out_;
}

// Speech that the end-of-speech detector takes for speech: a little silence, a tone, then silence
static void write_wav (string name, double silence_before, double tone, double silence_after) throws Error {
    const int RATE = 16000;
    var total = (int) ((silence_before + tone + silence_after) * RATE);
    var out_ = wav (name, total);
    for (var i = 0; i < total; i++) {
        var t = (double) i / RATE;
        var loud = t >= silence_before && t < silence_before + tone;
        out_.put_int16 ((int16) (loud ? Math.sin (t * 440 * 2 * Math.PI) * 9000 : 0));
    }
    out_.close ();
}

static void source (string name) {
    Environment.set_variable ("ORBY_AUDIO_SOURCE", "filesrc location=%s ! wavparse".printf (Path.build_filename (work, name)), true);
}

static void fake_myna () throws Error {
    DirUtils.create_with_parents (Path.build_filename (Environment.get_user_runtime_dir (), "myna"), 0700);
    var server = new Soup.Server (null);
    server.add_websocket_handler ("/", null, null, (server, message, path, connection) => {
        connection.send_text ("{\"type\": \"session.created\", \"protocol_version\": \"1\"}");
        connection.message.connect ((type, data) => {
            if (type == Soup.WebsocketDataType.TEXT && ((string) data.get_data ()).contains ("session.finish")) {
                recognitions++;
                connection.send_text ("{\"event\": \"transcription.done\", \"data\": {\"text\": \"%s\"}}".printf (transcript));
            }
        });
        connection.ref ();
    });
    server.listen (new UnixSocketAddress (Orby.Dictation.server_socket ()), 0);
    server.ref ();
}

static int64 size_of (string name) {
    try {
        return File.new_for_path (Path.build_filename (work, name)).query_info ("standard::size", FileQueryInfoFlags.NONE).get_size ();
    } catch (Error e) {
        return 0;
    }
}

static Gtk.Button? button_in (Gtk.Widget widget, string label) {
    var button = widget as Gtk.Button;
    if (button != null && button.label == label) return button;
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = button_in (child, label);
        if (found != null) return found;
    }
    return null;
}

async void run_tests (Gtk.Application app) throws Error {
    var bus = yield Bus.get (BusType.SESSION);
    var dictation = new FakeDictation ();
    bus.register_object ("/com/canonical/Myna/Dictation", dictation);
    yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", "com.canonical.Myna.Dictation", 0), null, DBusCallFlags.NONE, -1);
    fake_myna ();
    var music = new FakeMusic ();
    bus.register_object ("/org/mpris/MediaPlayer2", music);
    yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", "org.mpris.MediaPlayer2.music", 0), null, DBusCallFlags.NONE, -1);
    write_wav ("speech.wav", 0.4, 0.8, 2.0);
    write_wav ("silence.wav", 0, 0, 6.0);
    write_wav ("tone.wav", 0.2, 1.0, 0);

    var assistant = new Orby.Assistant ();
    assistant.runner.log_func = null;
    var window = new Orby.Window (app, assistant);
    var voice = new Orby.Voice (app, assistant, window);
    window.present ();
    window.wake ();
    yield settle (800);
    // One flat page with its header, which Stained Glass shows as glass
    assert (window.has_css_class ("glass"));
    window.visible = false;

    var voices = Environment.get_variable ("HAVE_VOICE_MODELS") != null;
    Environment.set_variable ("ORBY_AUDIO_SINK", "wavenc ! filesink location=" + Path.build_filename (work, "said.wav"), true);

    // Said, answered and spoken, without the window coming up
    source ("speech.wav");
    transcript = "mute the speakers";
    yield voice.listen (false);
    assert (recognitions == 1);
    assert (!window.visible && !voice.speaker.speaking);
    // The music stopped for the question and the answer, and went on afterwards
    yield settle (300);
    assert (music.pauses == 1 && music.plays == 1);
    var log = "";
    FileUtils.get_contents (Environment.get_variable ("FAKE_WPCTL_LOG"), out log);
    assert ("set-mute @DEFAULT_AUDIO_SINK@ 1" in log);
    if (voices) assert (size_of ("said.wav") > 20000);

    // What has to be allowed can be allowed on the overlay, with its own card, while the window stays away
    assistant.runner.settings.set_choice (Orby.Assistant.APP_ID, "audio.write", Marble.Choice.ASK);
    assistant.forget ();
    source ("speech.wav");
    var allowed = false;
    Marble.PendingCall? waiting = null;
    var asked = assistant.runner.card.connect ((call) => waiting = call);
    var watching = Timeout.add (100, () => {
        foreach (var open in app.get_windows ()) {
            var allow = open is Orby.Overlay && open.visible ? button_in (open, _("Allow")) : null;
            if (allow == null) continue;
            assert (!window.visible);
            // A click no person made allows nothing
            allow.clicked ();
            assert (waiting.state == Marble.CallState.ASKING);
            // Standing in for the person's click, which a test cannot make
            waiting.accept.begin (assistant.runner.gate.grant (waiting.id));
            allowed = true;
            return Source.REMOVE;
        }
        return Source.CONTINUE;
    });
    yield voice.listen (false);
    if (!allowed) Source.remove (watching);
    assert (allowed && waiting.state == Marble.CallState.DONE);
    assistant.runner.disconnect (asked);
    assistant.runner.settings.set_choice (Orby.Assistant.APP_ID, "audio.write", null);
    recognitions = 1;

    // Silence asks nothing
    source ("silence.wav");
    yield voice.listen (false);
    assert (recognitions == 1);
    yield settle (300);
    assert (music.pauses == music.plays && music.playback_status == "Playing");

    // The talk key: it listens until the key is let go
    source ("tone.wav");
    transcript = "take dictation";
    Timeout.add (700, () => {
        voice.release ();
        return Source.REMOVE;
    });
    yield voice.listen (true);
    assert (recognitions == 2 && dictation.toggled == 1);

    // The same asked in other words goes to the model, which starts dictation and says nothing
    source ("speech.wav");
    transcript = "type this for me";
    // The stand-in model answers by the conversation's first words
    assistant.forget ();
    FileUtils.unlink (Path.build_filename (work, "said.wav"));
    yield voice.listen (false);
    assert (dictation.toggled == 2 && size_of ("said.wav") == 0);

    // Orby's voice answers the person's own programs, such as the listener, and no sandboxed app. Which of the two this
    // test is depends on where it runs.
    var service = new Orby.VoiceService ();
    uint exported;
    var woken = false;
    service.woken.connect (() => woken = true);
    exported = bus.register_object ("/org/orbylis/orby/Voice", service);
    var sandboxed = FileUtils.test ("/.flatpak-info", FileTest.EXISTS);
    foreach (var method in new string[] { "Wake", "Status" }) {
        try {
            yield bus.call (bus.unique_name, "/org/orbylis/orby/Voice", "org.orbylis.orby.Voice1", method, null, null,
                            DBusCallFlags.NONE, -1);
            assert (!sandboxed);
        } catch (DBusError.ACCESS_DENIED e) {
            assert (sandboxed);
        }
    }
    assert (woken == !sandboxed);
    bus.unregister_object (exported);

    // While words are being dictated, Orby keeps out
    dictation.state = "recording";
    yield voice.listen (false);
    assert (recognitions == 3);
    yield voice.dictate ();
    assert (dictation.toggled == 2);
    // The music stays quiet for as long as words are being taken down
    yield settle (900);
    assert (music.playback_status == "Paused");
    dictation.state = "idle";
    yield settle (900);
    assert (music.playback_status == "Playing");

    yield settling_microphone ();

    assert (Orby.Speaker.aloud ("It is 57 °F in Hiram, GA.") == "It is 57 degrees in Hiram, Georgia.");
    assert (Orby.Speaker.aloud ("**High 61°F**, low 1° in Portland, OR") == "High 61 degrees, low 1 degree in Portland, Oregon");
    assert (Orby.Speaker.aloud ("14°C is 57°F") == "14 degrees Celsius is 57 degrees Fahrenheit");
    assert (Orby.Speaker.aloud ("Sure, OK. Your ID is on Gate 4F, Washington, DC.") == "Sure, OK. Your ID is on Gate 4F, Washington, DC.");

    assert (Orby.Speaker.aloud ("Paid on January 4, 2027 and Dec. 31.") == "Paid on January 4th, 2027 and December 31st.");
    assert (Orby.Speaker.aloud ("May 2, Mar 3, June 11-13") == "May 2nd, March 3rd, June 11th to 13th");
    assert (Orby.Speaker.aloud ("January 2027, March 4th, Marble 9") == "January 2027, March 4th, Marble 9");
    assert (Orby.Speaker.aloud ("January 4", false) == "January 4");

    assert (Orby.Speaker.shown ("**57 °F** on January 4", true) == "**57 °F** on January 4th");
    assert (Orby.Speaker.shown ("January 4", false) == "January 4");

    if (!voices) return;

    // What is heard as "Hey Orby" is what the voice says, and near misses are not
    var speaker = new Orby.Speaker ();
    Environment.set_variable ("ORBY_AUDIO_SINK", "wavenc ! filesink location=" + Path.build_filename (work, "wake.wav"), true);
    yield speaker.say ("Hey Orby.", "af_bella", 1.0, 1.0);
    Environment.set_variable ("ORBY_AUDIO_SINK", "wavenc ! filesink location=" + Path.build_filename (work, "other.wav"), true);
    yield speaker.say ("The weather is nice today.", "am_michael", 1.0, 1.0);
    assert (size_of ("wake.wav") > 10000 && size_of ("other.wav") > 10000);
    assert (heard ("wake.wav") == "HEY_ORBY");
    assert (heard ("other.wav") == null);

    // The listener, on its own, hears it and asks Orby to listen
    var orby = new FakeOrby ();
    bus.register_object ("/org/orbylis/orby/Voice", orby);
    yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", "org.orbylis.orby", 0), null, DBusCallFlags.NONE, -1);
    new GLib.Settings ("org.orbylis.orby").set_boolean ("hotword", true);
    Settings.sync ();
    write_samples ("heard.wav", load ("wake.wav"));
    source ("heard.wav");
    var listener = new Subprocess (SubprocessFlags.NONE, Environment.get_variable ("ORBY_LISTEN"));
    for (var i = 0; i < 100 && !("wake " in orby.actions); i++) yield settle (100);
    assert ("standby " in orby.actions && "wake " in orby.actions);
    // Turned off, it ends
    new GLib.Settings ("org.orbylis.orby").set_boolean ("hotword", false);
    Settings.sync ();
    yield listener.wait_check_async ();
    print ("orby voice: speech and wake word checks ran\n");
}

// Let go of after a failure or a change of devices, the microphone stays shut for a moment and then opens again
static async void settling_microphone () throws Error {
    var before = Environment.get_variable ("ORBY_AUDIO_SOURCE");
    Environment.set_variable ("ORBY_AUDIO_SOURCE", "audiotestsrc is-live=true", true);
    var microphone = new Orby.Microphone ();
    assert (microphone.start () && microphone.running);
    microphone.settle ();
    assert (!microphone.running);
    assert (microphone.start () && !microphone.running);
    yield settle (3200);
    assert (microphone.start () && microphone.running);
    var heard_again = false;
    microphone.heard.connect (() => heard_again = true);
    for (var i = 0; i < 100 && !heard_again; i++) yield settle (50);
    assert (heard_again);
    microphone.stop ();
    Environment.set_variable ("ORBY_AUDIO_SOURCE", before, true);
}

// A recording's samples at 16 kHz, with the quiet after it that a room gives
static float[] load (string name) throws Error {
    var pipeline = (Gst.Pipeline) Gst.parse_launch ("filesrc location=%s ! wavparse ! audioconvert ! audioresample ! ".printf (
        Path.build_filename (work, name)) + "appsink name=sink sync=false caps=audio/x-raw,format=F32LE,channels=1,rate=16000");
    var sink = (Gst.App.Sink) pipeline.get_by_name ("sink");
    pipeline.set_state (Gst.State.PLAYING);
    float[] all = {};
    while (true) {
        var sample = sink.pull_sample ();
        if (sample == null) break;
        Gst.MapInfo map;
        var buffer = sample.get_buffer ();
        assert (buffer.map (out map, Gst.MapFlags.READ));
        unowned float[] raw = (float[]) map.data;
        raw.length = (int) (map.size / sizeof (float));
        foreach (var x in raw) all += x;
        buffer.unmap (map);
    }
    pipeline.set_state (Gst.State.NULL);
    for (var i = 0; i < 24000; i++) all += 0;
    return all;
}

static string? heard (string name) throws Error {
    var kws = Orby.Sherpa.Kws.load (Orby.VoiceModels.wake_dir (), Orby.Listen.KEYWORDS);
    assert (kws != null);
    return kws.feed (load (name));
}

static void write_samples (string name, float[] samples) throws Error {
    var out_ = wav (name, samples.length);
    foreach (var x in samples) out_.put_int16 ((int16) (x.clamp (-1, 1) * 32767));
    out_.close ();
}

int main (string[] args) {
    Gtk.init ();
    Gst.init (ref args);
    Granite.init ();
    work = args[1];
    var app = new Gtk.Application ("org.orbylis.orby.voicetest", ApplicationFlags.NON_UNIQUE);
    try {
        app.register ();
    } catch (Error e) {
        error (e.message);
    }
    var loop = new MainLoop ();
    var ok = false;
    run_tests.begin (app, (obj, res) => {
        try {
            run_tests.end (res);
            ok = true;
        } catch (Error e) {
            printerr ("FAIL: %s\n", e.message);
        }
        loop.quit ();
    });
    loop.run ();
    if (ok) print ("orby voice: all checks passed\n");
    return ok ? 0 : 1;
}
