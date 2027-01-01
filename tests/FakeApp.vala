/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2027 Orbylis Desktop
 */

// Stands in for an app that offers Orby tools over org.orbylis.AssistantTools1: a calendar that keeps titles

[DBus (name = "org.orbylis.AssistantTools1")]
public class FakeCalendar : Object {
    internal string[] events = {};
    internal int invites = 0;
    internal int called = 0;

    private static Variant permission (string id, string label) {
        var entry = new VariantBuilder (new VariantType ("a{sv}"));
        entry.add ("{sv}", "id", new Variant.string (id));
        entry.add ("{sv}", "label", new Variant.string (label));
        entry.add ("{sv}", "remember", new Variant.boolean (true));
        return entry.end ();
    }

    private static Variant tool (string name, string kind, string permission, bool undoable) {
        var entry = new VariantBuilder (new VariantType ("a{sv}"));
        entry.add ("{sv}", "name", new Variant.string (name));
        entry.add ("{sv}", "title", new Variant.string (name.replace ("_", " ")));
        entry.add ("{sv}", "description", new Variant.string ("Calendar: " + name));
        entry.add ("{sv}", "input-schema", new Variant.string ("{\"type\":\"object\",\"properties\":{\"title\":{\"type\":\"string\"}}}"));
        entry.add ("{sv}", "kind", new Variant.string (kind));
        entry.add ("{sv}", "permissions", new Variant.strv ({ permission }));
        entry.add ("{sv}", "undoable", new Variant.boolean (undoable));
        return entry.end ();
    }

    public HashTable<string, Variant> describe (HashTable<string, Variant> options) throws DBusError, IOError {
        var result = new HashTable<string, Variant> (str_hash, str_equal);
        result["version"] = new Variant.uint32 (1);
        result["permissions"] = new Variant.array (VariantType.VARDICT, {
            permission ("calendar.read", "Read your calendar"), permission ("calendar.write", "Add to your calendar")
        });
        result["tools"] = new Variant.array (VariantType.VARDICT, {
            tool ("list_events", "read", "calendar.read", false),
            tool ("add_event", "change", "calendar.write", true),
            tool ("send_invite", "change", "calendar.write", false)
        });
        return result;
    }

    public HashTable<string, Variant> call_tool (string name, string arguments, HashTable<string, Variant> options)
            throws DBusError, IOError {
        called++;
        var result = new HashTable<string, Variant> (str_hash, str_equal);
        var text = "";
        try {
            var args = Json.from_string (arguments).get_object ();
            if (name == "add_event") {
                events += args.get_string_member ("title");
                result["undo-token"] = new Variant.string (events.length.to_string ());
                text = "Added.";
            } else if (name == "send_invite") {
                invites++;
                text = "Sent.";
            } else {
                text = events.length > 0 ? string.joinv ("; ", events) : "No events.";
            }
        } catch (Error e) {
            throw new IOError.FAILED (e.message);
        }
        result["text"] = new Variant.string (text);
        return result;
    }

    public void undo (string token) throws DBusError, IOError {
        events = events[0:int.parse (token) - 1];
    }
}

// Puts the calendar on the bus under the name of the desktop file the test script writes
static async void offer_calendar (DBusConnection bus, FakeCalendar calendar) throws Error {
    bus.register_object ("/org/orbylis/AssistantTools", calendar);
    yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", "org.example.calendar", 0), null, DBusCallFlags.NONE, -1);
}
