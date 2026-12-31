/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * Dictation, started from Orby: the desktop's dictation (Myna) types what is said into the field the person was in.
 * Orby only gets out of the way, gives that window the focus back and asks Myna to start.
 */
namespace Orby.Dictation {
    private const string NAME = "com.canonical.Myna.Dictation";
    private const string PATH = "/com/canonical/Myna/Dictation";
    private const string[] UNITS = { "myna.service", "myna-server.service" };

    public string server_socket () {
        return Path.build_filename (Environment.get_user_runtime_dir (), "myna", "server.sock");
    }

    /** Whether speech can be turned into text now */
    public bool ready () {
        return new Marble.Myna (server_socket ()).available;
    }

    /** What is said when what follows "Hey Orby" asks for typing rather than an answer */
    public bool asked_for (string words) {
        var plain = words.down ().replace (",", "").strip ();
        return plain in new string[] { "take dictation", "start typing", "take a dictation", "start dictation", "dictation" };
    }

    private async string? state (DBusConnection bus) throws Error {
        var reply = yield bus.call (NAME, PATH, "org.freedesktop.DBus.Properties", "Get",
                                    new Variant ("(ss)", NAME, "State"), new VariantType ("(v)"), DBusCallFlags.NONE, 3000);
        Variant value;
        reply.get ("(v)", out value);
        return value.get_string ();
    }

    /* Starts dictating into the window with the given id (0: leave the focus where it is) */
    public async void start (uint64 window) throws Error {
        var bus = yield Bus.get (BusType.SESSION);
        if (window != 0) {
            try {
                yield bus.call ("org.orbylis.gala.DesktopIntegration", "/org/orbylis/gala/DesktopIntegration",
                    "org.orbylis.gala.DesktopIntegration", "FocusWindow", new Variant ("(t)", window), null,
                    DBusCallFlags.NO_AUTO_START, 1000);
                // The window has the focus before words are typed
                Timeout.add (150, start.callback);
                yield;
            } catch (Error e) {
                debug ("%s", e.message);
            }
        }
        var now = yield state (bus);
        // Already dictating: a toggle would stop it
        if (now != "idle" && now != "notice" && now != "error") return;
        yield bus.call (NAME, PATH, NAME, "Toggle", null, null, DBusCallFlags.NONE, 5000);
    }

    /** Whether words are being dictated, so that nothing else listens */
    public async bool busy () {
        try {
            var bus = yield Bus.get (BusType.SESSION);
            var now = yield state (bus);
            return now == "loading" || now == "recording" || now == "transcribing" || now == "finalizing";
        } catch (Error e) {
            return false;
        }
    }

    /* Fetches the speech models and turns dictation on, as Keyboard settings does */
    public async void set_up (VoiceModels.Progress progress, Cancellable? cancel = null) throws Error {
        var install = new Subprocess (SubprocessFlags.STDOUT_PIPE, "orbylis-myna-models", "install");
        var lines = new DataInputStream (install.get_stdout_pipe ());
        string? why = null;
        string? line;
        while ((line = yield lines.read_line_async (Priority.DEFAULT, cancel)) != null) {
            try {
                var object = Json.from_string (line).get_object ();
                if (object.has_member ("fraction")) progress (object.get_double_member ("fraction"));
                if (object.has_member ("error")) why = object.get_string_member ("error");
                if (object.has_member ("metered")) why = _("The download waits for a connection that is not metered.");
            } catch (Error e) {
                debug ("%s", e.message);
            }
        }
        yield install.wait_async (cancel);
        if (why != null || !install.get_successful ()) {
            throw new IOError.FAILED (why ?? _("The speech models could not be downloaded."));
        }
        var args = new string[] { "systemctl", "--user", "enable", "--now" };
        foreach (var unit in UNITS) args += unit;
        var enable = new Subprocess.newv (args, SubprocessFlags.NONE);
        yield enable.wait_check_async (cancel);
    }
}
