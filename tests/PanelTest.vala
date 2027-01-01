/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Orby and an app's open Ask panel, in two processes. Run by tests/panel-test.sh: "writer" is the example app, with a
// real Marble panel on a headless display; without it, this is Orby, with a stand-in for the window manager.

[DBus (name = "org.example.Test")]
public class Control : Object {
    internal Marble.AskPanel panel;
    internal Gtk.Revealer revealer;
    internal Marble.PendingCall? last = null;
    internal int reads_done = 0;
    internal string added = "";

    public int reads () throws DBusError, IOError {
        return reads_done;
    }

    public string applied () throws DBusError, IOError {
        return added;
    }

    public void set_private (bool value) throws DBusError, IOError {
        panel.private_content = value;
    }

    public void hide () throws DBusError, IOError {
        revealer.reveal_child = false;
    }

    // Stands for the person's click on the card
    public async void accept () throws Error {
        yield last.accept (panel.tools.gate.grant (last.id));
    }
}

int writer () {
    var app = new Gtk.Application ("org.example.Writer", ApplicationFlags.DEFAULT_FLAGS);
    app.activate.connect (() => {
        var control = new Control ();
        var panel = control.panel = new Marble.AskPanel () { system_prompt = "You help with a note." };
        panel.context_func = (done) => {
            control.reads_done++;
            done ("The meeting is on Friday.");
        };
        var registry = new Marble.ToolRegistry ();
        try {
            registry.add (new Marble.FuncTool ("document.append", "Add text to the note",
                "{\"type\":\"object\",\"properties\":{\"text\":{\"type\":\"string\"}}}", Marble.ToolTier.DRAFT, { "document.write" },
                (ctx, args) => new Marble.ToolResult (args.get_string_member ("text")),
                (ctx, args, prepared) => { control.added += prepared.text; }));
            panel.use_tools (registry, "org.example.Writer");
            panel.tools.log_func = null;
            panel.tools.card.connect ((call) => control.last = call);
            app.get_dbus_connection ().register_object ("/org/example/Test", control);
        } catch (Error e) {
            error ("%s", e.message);
        }
        control.revealer = new Gtk.Revealer () { child = panel, reveal_child = true, transition_duration = 0 };
        new Gtk.ApplicationWindow (app) { child = control.revealer, default_width = 400, default_height = 500 }.present ();
    });
    return app.run ();
}

[DBus (name = "org.orbylis.gala.DesktopIntegration")]
public class FakeGala : Object {
    public struct Window {
        uint64 uid;
        HashTable<string, Variant> properties;
    }

    public Window[] get_windows () throws DBusError, IOError {
        var properties = new HashTable<string, Variant> (str_hash, str_equal);
        properties["app-id"] = new Variant.string ("org.example.Writer.desktop");
        properties["has-focus"] = new Variant.boolean (true);
        return { Window () { uid = 1, properties = properties } };
    }
}

static async void settle (uint ms = 300) {
    Timeout.add (ms, settle.callback);
    yield;
}

static async Variant? test_call (DBusConnection bus, string method, Variant? args = null) throws Error {
    var reply = yield bus.call ("org.example.Writer", "/org/example/Test", "org.example.Test", method, args, null,
                                DBusCallFlags.NONE, 5000);
    return reply.n_children () > 0 ? reply.get_child_value (0) : null;
}

static async int reads (DBusConnection bus) throws Error {
    return (yield test_call (bus, "Reads")).get_int32 ();
}

static async void request_name (DBusConnection bus, string name) throws Error {
    yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", name, 0), null, DBusCallFlags.NONE, -1);
}

static async string ask (Orby.Assistant assistant, string question) {
    try {
        return (yield assistant.ask (question, (piece) => {}, new Cancellable ())) ?? "";
    } catch (Error e) {
        return "error: " + e.message;
    }
}

static async void run_tests () throws Error {
    var bus = yield Bus.get (BusType.SESSION);
    bus.register_object ("/org/orbylis/gala/DesktopIntegration", new FakeGala ());
    yield request_name (bus, "org.orbylis.gala.DesktopIntegration");
    yield request_name (bus, "org.orbylis.orby");

    yield offer_calendar (bus, new FakeCalendar ());
    var assistant = new Orby.Assistant ();
    assistant.runner.log_func = null;
    // The first use of an app's tool is asked about; allowing stands for the person's click
    assistant.runner.card.connect ((call) => call.changed.connect (() => {
        if (call.state != Marble.CallState.ASKING) return;
        Idle.add (() => {
            call.accept.begin (assistant.runner.gate.grant (call.id));
            return false;
        });
    }));
    var notices = new StringBuilder ();
    assistant.notice.connect ((text) => notices.append (text + "\n"));
    assistant.consent_needed.connect ((model, answer) => answer (true, false));
    yield assistant.refresh ();

    yield assistant.look_around ();
    assert (assistant.app != null && assistant.app.name == "Writer");
    assert ((yield reads (bus)) == 0);

    // The panel's content goes with the question, its draft tool is offered, and the card is accepted in the app
    var reply = yield ask (assistant, "add the meeting to my note");
    yield settle ();
    assert (reply == "Suggested.");
    assert ((yield reads (bus)) == 1);
    assert (assistant.runner.history_holds_private);
    assert ("Waiting for you in Writer" in notices.str);
    assert ((yield test_call (bus, "Applied")).get_string () == "");
    yield test_call (bus, "Accept");
    assert ((yield test_call (bus, "Applied")).get_string () == "Friday");
    var log = "";
    FileUtils.get_contents (Environment.get_variable ("FAKE_LOG"), out log);
    assert ("app.document.append" in log);

    // Removed with the chip: nothing is read
    assistant.leave_app ();
    assistant.forget ();
    yield ask (assistant, "hello");
    assert ((yield reads (bus)) == 1);

    // A cloud model gets nothing of the app's until the person allows it, and never what is private
    foreach (var m in assistant.models.data) {
        if (m.origin.has_prefix ("cloud:")) assistant.choose (m);
    }
    assert (assistant.model.origin.has_prefix ("cloud:"));
    yield assistant.look_around ();
    assistant.forget ();
    notices.truncate (0);
    yield ask (assistant, "what is in my note?");
    assert ("allow it in Orby settings" in notices.str && (yield reads (bus)) == 1);
    // Nor the person's calendar and tasks
    assert (!assistant.runner.registry.find ("calendar.list_events").offered);
    assert ((yield assistant.runner.call_tool ("calendar.list_events", "{}")).has_prefix ("There is no tool"));

    new GLib.Settings ("org.orbylis.orby").set_boolean ("share-personal-data", true);
    yield test_call (bus, "SetPrivate", new Variant ("(b)", true));
    yield assistant.look_around ();
    notices.truncate (0);
    yield ask (assistant, "what is in my note?");
    assert ("stays on your computers" in notices.str && (yield reads (bus)) == 1);

    yield test_call (bus, "SetPrivate", new Variant ("(b)", false));
    yield assistant.look_around ();
    notices.truncate (0);
    yield ask (assistant, "what is in my note?");
    assert (!("stays on" in notices.str) && (yield reads (bus)) == 2);
    assert (assistant.runner.registry.find ("calendar.list_events").offered);

    // A closed panel is not there
    yield test_call (bus, "Hide");
    yield settle (600);
    yield assistant.look_around ();
    assert (assistant.app == null);
}

int main (string[] args) {
    if (args.length > 1 && args[1] == "writer") return writer ();
    var loop = new MainLoop ();
    var ok = false;
    run_tests.begin ((obj, res) => {
        try {
            run_tests.end (res);
            ok = true;
        } catch (Error e) {
            printerr ("FAIL: %s\n", e.message);
        }
        loop.quit ();
    });
    loop.run ();
    if (ok) print ("orby panel: all checks passed\n");
    return ok ? 0 : 1;
}
