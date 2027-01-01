/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * Waits for "Hey Orby". A user service that runs only while that is turned on: it listens on this computer, keeps
 * nothing, and on hearing the phrase asks Orby to listen. It stops listening while the screen is locked, the
 * microphone is muted, words are being dictated, or AI is off.
 */
class Orby.Listen : Object {
    // "HEY ORBY" and "HEY ORBIE" as the spotter's model writes them
    public const string KEYWORDS = "▁HE Y ▁OR B Y @HEY_ORBY\n▁HE Y ▁OR B I E @HEY_ORBY\n";

    private Microphone microphone = new Microphone ();
    private Sherpa.Kws kws;
    private Gst.DeviceMonitor devices = new Gst.DeviceMonitor ();
    private GLib.Settings settings;
    private DBusConnection bus;
    private MainLoop loop = new MainLoop ();
    private bool locked = false;
    private bool muted = false;
    private bool dictating = false;
    private bool checking = false;
    private int64 last_wake = 0;

    private async void call_orby (string method) {
        try {
            yield bus.call ("org.orbylis.orby", "/org/orbylis/orby/Voice", "org.orbylis.orby.Voice1", method, null, null,
                            DBusCallFlags.NONE, 30000);
        } catch (Error e) {
            warning ("Could not reach Orby: %s", e.message);
        }
    }

    private void take (float[] samples) {
        if (kws.feed (samples) == null) return;
        // One phrase is heard once
        var now = get_monotonic_time ();
        if (now - last_wake < 2 * TimeSpan.SECOND) return;
        last_wake = now;
        call_orby.begin ("Wake");
    }

    private bool wanted () {
        var gate = Marble.AiGate.get_default ();
        return settings.get_boolean ("hotword") && gate.available && !locked && !muted && !dictating;
    }

    private void update () {
        if (wanted ()) {
            if (!microphone.running && !microphone.start ()) warning ("The microphone could not be used");
        } else {
            microphone.stop ();
        }
    }

    // Muted and dictating are asked for now and then: neither says when it changes to everyone
    private async void check () {
        if (checking) return;
        checking = true;
        try {
            var wpctl = new Subprocess (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE, "wpctl",
                                        "get-volume", "@DEFAULT_AUDIO_SOURCE@");
            string? said;
            yield wpctl.communicate_utf8_async (null, null, out said, null);
            muted = said != null && "[MUTED]" in said;
        } catch (Error e) {
            muted = false;
        }
        dictating = yield Dictation.busy ();
        checking = false;
        update ();
    }

    // A microphone that came or went: open the one in use afresh
    private void watch_devices () {
        devices.add_filter ("Audio/Source", null);
        devices.get_bus ().add_watch (Priority.DEFAULT, (bus, message) => {
            if (message.type == Gst.MessageType.DEVICE_ADDED || message.type == Gst.MessageType.DEVICE_REMOVED) {
                microphone.settle ();
            }
            return Source.CONTINUE;
        });
        if (!devices.start ()) warning ("Changes of microphone will not be noticed");
    }

    private async int start () {
        var source = SettingsSchemaSource.get_default ();
        if (source.lookup ("org.orbylis.orby", true) == null) return 1;
        settings = new GLib.Settings ("org.orbylis.orby");
        if (!settings.get_boolean ("hotword")) return 0;
        var loaded = Sherpa.Kws.load (VoiceModels.wake_dir (), KEYWORDS);
        if (loaded == null) {
            warning ("The wake word model is not installed");
            return 0;
        }
        kws = (owned) loaded;
        try {
            bus = yield Bus.get (BusType.SESSION);
        } catch (IOError e) {
            warning ("%s", e.message);
            return 1;
        }
        bus.signal_subscribe (null, "org.gnome.ScreenSaver", "ActiveChanged", "/org/gnome/ScreenSaver", null,
            DBusSignalFlags.NONE, (c, sender, path, iface, name, parameters) => {
                parameters.get ("(b)", out locked);
                update ();
            });
        microphone.heard.connect (take);
        microphone.failed.connect (() => microphone.settle ());
        watch_devices ();
        settings.changed["hotword"].connect (() => {
            if (!settings.get_boolean ("hotword")) loop.quit ();
        });
        Marble.AiGate.get_default ().notify["available"].connect (update);
        // Orby is kept ready, so that nothing said after the phrase is lost while it starts
        call_orby.begin ("Standby");
        Timeout.add_seconds (2, () => {
            check.begin ();
            return Source.CONTINUE;
        });
        update ();
        return -1;
    }

    public static int run (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        Gst.init (ref args);
        var listen = new Listen ();
        int status = -1;
        listen.start.begin ((o, res) => {
            status = listen.start.end (res);
            if (status >= 0) listen.loop.quit ();
        });
        if (status < 0) listen.loop.run ();
        return status < 0 ? 0 : status;
    }
}
