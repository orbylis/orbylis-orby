/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

class Orby.Application : Gtk.Application {
    private Window? window = null;
    private Assistant? assistant = null;
    private bool waiting = false;
    private Voice? voice = null;
    private VoiceService voice_service = new VoiceService ();
    // Whether the talk key is down
    private bool talking = false;
    private bool held_ready = false;

    public Application () {
        // Started by a voice call, it must still be there when the call is delivered
        Object (application_id: Assistant.APP_ID, flags: ApplicationFlags.DEFAULT_FLAGS, inactivity_timeout: 10000);
    }

    protected override void startup () {
        base.startup ();
        Granite.init ();

        var css = new Gtk.CssProvider ();
        css.load_from_string (Orby.STYLE);
        Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);

        var quit_action = new SimpleAction ("quit", null);
        quit_action.activate.connect (() => quit ());
        add_action (quit_action);
        set_accels_for_action ("app.quit", { "<Control>q" });

        // The shortcut's and the listener's ways in; none of them takes the focus
        voice_service.woken.connect (() => heard.begin (false));
        voice_service.talking.connect ((down) => {
            talking = down;
            if (down) heard.begin (true);
            else if (voice != null) voice.release ();
        });
        // While "Hey Orby" is listened for, Orby stays ready
        voice_service.standing_by.connect (() => {
            if (!held_ready) hold ();
            held_ready = true;
        });

        // AI turned off while Orby is open: it goes at once
        var gate = Marble.AiGate.get_default ();
        gate.notify["available"].connect (() => {
            if (!gate.available && window != null) {
                voice.stop ();
                // An agent answering a typed question is stopped too
                window.stop ();
                window.destroy ();
                window = null;
                quit ();
            }
        });
    }

    // The conversation and its window, made the first time they are needed
    private void ensure () {
        if (window != null) return;
        assistant = new Assistant ();
        window = new Window (this, assistant);
        voice = new Voice (this, assistant, window);
        window.talk_wanted.connect (() => voice.listen.begin (false));
        window.dictation_wanted.connect (() => voice.dictate.begin ());
        window.silence_wanted.connect (() => voice.speaker.stop ());
        window.setup_wanted.connect (() => voice_service.fetch.begin ());
        window.answered.connect ((reply) => {
            voice.answered.begin (reply, new GLib.Settings (Assistant.APP_ID).get_string ("speak") == "always");
        });
    }

    private async void heard (bool held) {
        hold ();
        if (yield ai_on ()) {
            ensure ();
            // The key may have been let go while Orby was still starting: that was a tap
            yield voice.listen (held && talking);
        }
        release ();
    }

    public override bool dbus_register (DBusConnection connection, string object_path) throws Error {
        base.dbus_register (connection, object_path);
        connection.register_object ("/org/orbylis/orby/Voice", voice_service);
        return true;
    }

    // With AI off there is no Orby: the activation ends without a window
    private async bool ai_on () {
        var gate = Marble.AiGate.get_default ();
        // Without the system's setting the gate asks the model service, which takes a moment
        for (var i = 0; i < 20 && !gate.available; i++) {
            var source = SettingsSchemaSource.get_default ();
            if (source.lookup ("org.orbylis.ai", true) != null && Environment.get_variable ("ORBYLIS_MODELS_SOCKET") == null) break;
            Timeout.add (100, ai_on.callback);
            yield;
        }
        return gate.available;
    }

    protected override void activate () {
        if (waiting) return;
        // The shortcut puts Orby away when it is in front
        if (window != null && window.visible && window.is_active) {
            window.close ();
            return;
        }
        waiting = true;
        hold ();
        open_window.begin ();
    }

    private async void open_window () {
        if (yield ai_on ()) {
            ensure ();
            // Before the window takes the focus: which app the person is in
            yield assistant.look_around ();
            window.present ();
            window.wake ();
        }
        waiting = false;
        release ();
    }

    public static int main (string[] args) {
        // Started by an agent, to hand it the running Orby's tools
        if (args.length == 3 && args[1] == "--mcp") return ToolServer.pipe (args[2]);
        Intl.setlocale (LocaleCategory.ALL, "");
        Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
        Intl.textdomain (GETTEXT_PACKAGE);
        Environment.set_application_name (_("Orby"));
        Gst.init (ref args);
        return new Application ().run (args);
    }
}
