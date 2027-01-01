/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * Orby's voice, from outside its window: the talk shortcut and the "Hey Orby" listener start it, and the settings page
 * sets it up, plays a voice and turns listening on. The other voice settings are ordinary keys the page changes itself.
 *
 * All of this works the microphone, so no sandboxed app may call it, including the apps that are allowed to talk to
 * Orby so that it can use their Ask panels.
 */
[DBus (name = "org.orbylis.orby.Voice1")]
public class Orby.VoiceService : Object {
    private const string UNIT = "orbylis-orby-listen.service";

    private Speaker speaker = new Speaker ();
    private double progress = -1;
    private string problem = "";

    /** Something in Status changed */
    public signal void changed ();

    // What the calls ask of the application
    [DBus (visible = false)]
    public signal void woken ();
    [DBus (visible = false)]
    public signal void talking (bool down);
    [DBus (visible = false)]
    public signal void standing_by ();

    private async void admit (BusName sender) throws DBusError, IOError {
        var bus = yield Bus.get (BusType.SESSION);
        var reply = yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "GetConnectionCredentials", new Variant ("(s)", sender), new VariantType ("(a{sv})"), DBusCallFlags.NONE, 5000);
        var process = reply.get_child_value (0).lookup_value ("ProcessID", VariantType.UINT32);
        // A process whose root cannot be looked at is not trusted either
        var root = process != null ? "/proc/%u/root".printf (process.get_uint32 ()) : null;
        if (root == null || Posix.access (root + "/", Posix.F_OK) != 0 || Posix.access (root + "/.flatpak-info", Posix.F_OK) == 0) {
            throw new DBusError.ACCESS_DENIED ("Sandboxed apps may not use Orby's voice");
        }
    }

    /** "Hey Orby" was heard */
    public async void wake (BusName sender) throws DBusError, IOError {
        yield admit (sender);
        woken ();
    }

    /** The talk key went down */
    public async void talk_start (BusName sender) throws DBusError, IOError {
        yield admit (sender);
        talking (true);
    }

    public async void talk_stop (BusName sender) throws DBusError, IOError {
        yield admit (sender);
        talking (false);
    }

    /** The listener is running: Orby stays ready */
    public async void standby (BusName sender) throws DBusError, IOError {
        yield admit (sender);
        standing_by ();
    }

    public async string status (BusName sender) throws DBusError, IOError {
        yield admit (sender);
        var b = new Json.Builder ();
        b.begin_object ();
        b.set_member_name ("installed").add_boolean_value (VoiceModels.installed ());
        b.set_member_name ("dictation").add_boolean_value (Dictation.ready ());
        b.set_member_name ("download_bytes").add_int_value (VoiceModels.download_bytes ());
        b.set_member_name ("progress").add_double_value (progress);
        b.set_member_name ("error").add_string_value (problem);
        b.set_member_name ("voices").begin_array ();
        foreach (var v in Speaker.voices ()) {
            b.begin_object ();
            b.set_member_name ("id").add_string_value (v.id);
            b.set_member_name ("name").add_string_value (v.name);
            b.end_object ();
        }
        b.end_array ().end_object ();
        return Json.to_string (b.get_root (), false);
    }

    /* Returns at once; Status and changed () follow it */
    public async void set_up (BusName sender) throws DBusError, IOError {
        yield admit (sender);
        if (progress < 0) fetch.begin ();
    }

    [DBus (visible = false)]
    public async void fetch () {
        GLib.Application.get_default ().hold ();
        progress = 0;
        problem = "";
        changed ();
        try {
            var needs_dictation = !Dictation.ready ();
            var share = needs_dictation ? 0.3 : 1.0;
            var last = 0.0;
            VoiceModels.Progress report = (fraction) => {
                progress = fraction * share;
                if (progress - last > 0.01) {
                    last = progress;
                    changed ();
                }
            };
            yield VoiceModels.download (report);
            if (needs_dictation) {
                yield Dictation.set_up ((fraction) => {
                    progress = 0.3 + fraction * 0.7;
                    changed ();
                });
            }
        } catch (Error e) {
            problem = e.message;
        }
        progress = -1;
        changed ();
        GLib.Application.get_default ().release ();
    }

    public async void sample (string voice, BusName sender) throws DBusError, IOError {
        yield admit (sender);
        var settings = new GLib.Settings (Assistant.APP_ID);
        sample_said.begin (_("Hello, I am Orby. It is twelve degrees and cloudy."), voice, settings.get_double ("speed"),
                           settings.get_double ("volume"));
    }

    // Played with the music paused, as anything Orby says is
    private async void sample_said (string text, string voice, double speed, double volume) {
        yield MediaPack.hold ();
        yield speaker.say (text, voice, speed, volume);
        yield MediaPack.resume ();
    }

    public async void set_hotword (bool listen, BusName sender) throws DBusError, IOError {
        yield admit (sender);
        if (listen && !VoiceModels.installed ()) throw new IOError.FAILED (_("Set up voice first."));
        new GLib.Settings (Assistant.APP_ID).set_boolean ("hotword", listen);
        try {
            var systemctl = new Subprocess (SubprocessFlags.NONE, "systemctl", "--user", listen ? "enable" : "disable",
                                            "--now", UNIT);
            yield systemctl.wait_check_async ();
        } catch (Error e) {
            throw new IOError.FAILED ("%s", e.message);
        }
        changed ();
    }
}
