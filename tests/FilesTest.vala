/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Finding files through a real index held in memory, and timers told by the real notifying service

[DBus (name = "org.freedesktop.Notifications")]
class Notifications : Object {
    public string work;

    public uint32 notify (string app, uint32 replaces, string icon, string summary, string body, string[] actions,
                          HashTable<string, Variant> hints, int timeout) throws Error {
        var log = FileStream.open (Path.build_filename (work, "told"), "a");
        log.printf ("%s|%s\n", summary, body.replace ("\n", " "));
        return 1;
    }
}

static void add_file (StringBuilder to, string path, string kind, string text) {
    var uri = File.new_for_path (path).get_uri ();
    to.append ("<%s> a nfo:FileDataObject ; nie:url '%s' ; nfo:fileName \"%s\" ; nfo:fileLastModified '2026-05-04T10:00:00Z' ; nie:interpretedAs <c:%s> . "
        .printf (uri, uri, Path.get_basename (path), uri));
    to.append ("<c:%s> a %s ; nie:isStoredAs <%s> ; nie:plainTextContent \"%s\" . ".printf (uri, kind, uri, text));
}

static int serve (string work, string mine, string other) throws Error {
    var bus = Bus.get_sync (BusType.SESSION);
    var index = Tsparql.SparqlConnection.new (Tsparql.SparqlConnectionFlags.NONE, null, Tsparql.sparql_get_ontology_nepomuk (), null);
    var data = new StringBuilder ("INSERT DATA { ");
    add_file (data, mine + "/boiler.txt", "nfo:Document", "the boiler was serviced in May");
    add_file (data, mine + "/lease.pdf", "nfo:PaginatedTextDocument", "The tenant pays the rent on the first");
    add_file (data, mine + "/boiler link.txt", "nfo:Document", "secret boiler words");
    add_file (data, mine + "/boiler.sh", "nfo:Document", "a script");
    add_file (data, mine + "/.boiler.swp", "nfo:Document", "boiler");
    add_file (data, mine + "/gone boiler.txt", "nfo:Document", "boiler");
    add_file (data, other + "/boiler secrets.txt", "nfo:Document", "secret boiler words");
    data.append ("}");
    index.update (data.str, null);
    var endpoint = new Tsparql.EndpointDBus (index, bus, null, null);
    var notifications = new Notifications () { work = work };
    bus.register_object ("/org/freedesktop/Notifications", notifications);
    var loop = new MainLoop ();
    var names = 0;
    foreach (var name in new string[] { "org.freedesktop.Tracker3.Miner.Files", "org.freedesktop.Notifications" }) {
        Bus.own_name_on_connection (bus, name, BusNameOwnerFlags.NONE, () => {
            if (++names == 2) {
                try {
                    FileUtils.set_contents (Path.build_filename (work, "ready"), "");
                } catch (FileError e) {
                    error (e.message);
                }
            }
        });
    }
    loop.run ();
    assert (endpoint != null);
    return 0;
}

async string call (Orby.Assistant assistant, string tool, string arguments) {
    assistant.runner.begin_turn ("please");
    var out_ = yield assistant.runner.call_tool (tool, arguments);
    assistant.runner.end_turn ();
    return out_;
}

static string told (string work) {
    string text = "";
    try {
        FileUtils.get_contents (Path.build_filename (work, "told"), out text);
    } catch (FileError e) {
    }
    return text;
}

async void rest (uint milliseconds) {
    Timeout.add (milliseconds, rest.callback);
    yield;
}

async void run_checks (string work, string mine, string other, string notifier) throws Error {
    var assistant = new Orby.Assistant ();
    var cards = new GenericArray<Marble.PendingCall> ();
    assistant.runner.card.connect ((c) => cards.add (c));
    var registry = assistant.runner.registry;
    assert (registry.find ("files.search") != null && registry.find ("files.open") != null);
    assert (registry.find ("files.trash") == null && registry.find ("files.rename") == null);

    // By words inside: only what is in the folder, still there, not hidden and not a link leading out
    var found = yield call (assistant, "files.search", "{\"words\":\"boiler\"}");
    assert (mine + "/boiler.txt" in found && "serviced" in found);
    assert (!("secret" in found) && !(".boiler.swp" in found) && !("gone boiler" in found));
    // By name, kind and day
    found = yield call (assistant, "files.search", "{\"name\":\"LEASE\",\"modified_after\":\"2026-05-01\",\"modified_before\":\"2026-06-01\"}");
    assert ("lease.pdf" in found && !("boiler" in found));
    found = yield call (assistant, "files.search", "{\"name\":\"lease\",\"modified_after\":\"2026-07-01\"}");
    assert ("Nothing was found" in found);
    found = yield call (assistant, "files.search", "{\"kind\":\"document\",\"name\":\"boiler\"}");
    assert ("boiler.txt" in found);
    // Words that would mean something to the index are taken as words
    found = yield call (assistant, "files.search", "{\"words\":\"boiler OR \\\"rent\"}");
    assert ("Nothing was found" in found);
    // Another folder cannot be searched or read, by any spelling
    found = yield call (assistant, "files.search", "{\"name\":\"boiler\",\"folder\":\"%s\"}".printf (other));
    assert (!("secret" in found));
    foreach (var path in new string[] { other + "/boiler secrets.txt", mine + "/../private/boiler secrets.txt", mine + "/boiler link.txt" }) {
        found = yield call (assistant, "files.read", "{\"path\":\"%s\"}".printf (path));
        assert (!("secret boiler words" in found));
    }
    // Plain text is read from the file, a PDF from what the index took out of it
    found = yield call (assistant, "files.read", "{\"path\":\"%s/boiler.txt\"}".printf (mine));
    assert ("serviced in May" in found);
    found = yield call (assistant, "files.read", "{\"path\":\"%s/lease.pdf\"}".printf (mine));
    assert ("rent on the first" in found);
    // Opening asks first once outside text was read, as here; and even allowed, a program is not started
    var asked = false;
    Marble.PendingCall? waiting = null;
    var allow = assistant.runner.card.connect ((c) => waiting = c);
    var watch = Timeout.add (100, () => {
        if (waiting == null || waiting.state != Marble.CallState.ASKING) return Source.CONTINUE;
        asked = true;
        waiting.accept.begin (assistant.runner.gate.grant (waiting.id));
        return Source.REMOVE;
    });
    found = yield call (assistant, "files.open", "{\"path\":\"%s/boiler.sh\"}".printf (mine));
    if (!asked) Source.remove (watch);
    assert (asked && "does not start" in found);
    assistant.runner.disconnect (allow);
    assistant.forget ();

    // No folders, no file tools; and back
    var settings = new GLib.Settings (Orby.Assistant.APP_ID);
    settings.set_value ("folders", new Variant.maybe (null, new Variant.strv ({})));
    yield rest (200);
    assert (registry.find ("files.search") == null && registry.find ("files.open") == null);
    settings.set_value ("folders", new Variant.maybe (null, new Variant.strv ({ mine })));
    yield rest (200);
    assert (registry.find ("files.search") != null);

    // A timer is set without asking, can be taken back, and the service is started for it
    cards.remove_range (0, cards.length);
    found = yield call (assistant, "timer.start", "{\"minutes\":5,\"label\":\"pasta\"}");
    assert ("Timer set for 5 minutes" in found);
    assert (cards.length == 1 && cards[0].state == Marble.CallState.DONE && cards[0].tool.undoable);
    string log;
    FileUtils.get_contents (Path.build_filename (work, "systemctl.log"), out log);
    assert ("--user enable --now orbylis-orby-timers.service" in log);
    yield cards[0].undo ();
    assert (!FileUtils.test (Orby.Timers.path (), FileTest.EXISTS));

    // When nothing would tell it, nothing is set
    FileUtils.set_contents (Path.build_filename (work, "no-systemd"), "");
    found = yield call (assistant, "timer.start", "{\"seconds\":5}");
    assert ("nothing was set" in found && Orby.Timers.load ().length == 0);
    FileUtils.unlink (Path.build_filename (work, "no-systemd"));

    found = yield call (assistant, "reminder.set", "{\"at\":\"2020-01-01T10:00\",\"text\":\"late\"}");
    assert ("passed" in found);
    var tomorrow = new DateTime.now_local ().add_days (1).format ("%Y-%m-%dT09:30");
    found = yield call (assistant, "reminder.set", "{\"at\":\"%s\",\"text\":\"call the dentist\"}".printf (tomorrow));
    assert ("Reminder set" in found);
    found = yield call (assistant, "reminder.list", "{}");
    assert ("call the dentist" in found);
    var id = Orby.Timers.load ()[0].id;
    yield call (assistant, "reminder.cancel", "{\"id\":\"%s\"}".printf (id));
    assert (Orby.Timers.load ().length == 0);

    // The service tells what came due while it was not running, then what comes due, and what is added meanwhile
    Orby.Timers.add (new Orby.Due () { id = "old", at = get_real_time () / 1000000 - 600, text = "water the plants" });
    Orby.Timers.add (new Orby.Due () { id = "later", at = get_real_time () / 1000000 + 3600, text = "not yet" });
    var service = new Subprocess (SubprocessFlags.NONE, notifier);
    yield rest (1500);
    assert ("Reminder|water the plants Was due" in told (work));
    yield call (assistant, "timer.start", "{\"seconds\":1,\"label\":\"<eggs>\"}");
    yield rest (2500);
    assert ("Timer finished|&lt;eggs&gt;" in told (work));
    assert (!("not yet" in told (work)));
    assert (Orby.Timers.load ().length == 1);
    service.force_exit ();
}

int main (string[] args) {
    Intl.setlocale (LocaleCategory.ALL, "");
    if (args.length == 5 && args[1] == "--services") {
        try {
            return serve (args[2], args[3], args[4]);
        } catch (Error e) {
            stderr.printf ("FAIL: %s\n", e.message);
            return 1;
        }
    }
    var loop = new MainLoop ();
    var failed = false;
    run_checks.begin (args[1], args[2], args[3], args[4], (o, res) => {
        try {
            run_checks.end (res);
        } catch (Error e) {
            stderr.printf ("FAIL: %s\n", e.message);
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    if (!failed) print ("orby files and timers: all checks passed\n");
    return failed ? 1 : 0;
}
