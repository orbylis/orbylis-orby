/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * An app with its Ask panel open. It offers what is open and its tools over org.orbylis.AssistantTools1 (the Active
 * object); an app not yet updated for that is worked with over org.orbylis.Marble.AskPanel1, which stays for one release.
 * Either way the tools run in the app, under the app's own policy and cards.
 */
class Orby.AskApp : Marble.RemoteTools {
    private const string PATH = "/org/orbylis/Marble/AskPanel";
    private const string INTERFACE = "org.orbylis.Marble.AskPanel1";
    // Set before the app's own tool names, so they are never taken for Orby's
    private const string PREFIX = "app.";

    private class RemoteTool {
        public string name;
        public string description;
        public string schema;
        public bool reads;
    }

    public string id { get; private set; }
    public string name { get; private set; }
    /* The app's unique name on the bus, to tell its signals from anyone else's */
    public string owner { get; private set; }
    public string system_prompt { get; private set; default = ""; }
    public bool is_private { get; private set; default = false; }
    /* What the panel shared, after read () */
    public string context { get; private set; default = ""; }
    public string? source { get; private set; default = null; }

    /* The app over the shared contract; null for one that only knows AskPanel1, whose tools are then run as remote ones */
    public Marble.AssistantApp? offered { get; private set; default = null; }

    private DBusConnection bus;
    private GenericArray<RemoteTool> tools = new GenericArray<RemoteTool> ();
    private string turn = "";

    /* The app whose window has the focus, or null when that cannot be told */
    public static async string? focused (DBusConnection bus, out uint64 window) {
        window = 0;
        try {
            var reply = yield bus.call ("org.orbylis.gala.DesktopIntegration", "/org/orbylis/gala/DesktopIntegration",
                "org.orbylis.gala.DesktopIntegration", "GetWindows", null, new VariantType ("(a(ta{sv}))"),
                DBusCallFlags.NO_AUTO_START, 500);
            var windows = reply.get_child_value (0);
            for (var i = 0; i < windows.n_children (); i++) {
                var properties = windows.get_child_value (i).get_child_value (1);
                var focus = properties.lookup_value ("has-focus", VariantType.BOOLEAN);
                var app = properties.lookup_value ("app-id", VariantType.STRING);
                if (focus == null || !focus.get_boolean () || app == null) continue;
                var id = app.get_string ();
                window = windows.get_child_value (i).get_child_value (0).get_uint64 ();
                return id.has_suffix (".desktop") ? id.substring (0, id.length - 8) : id;
            }
        } catch (Error e) {
            debug ("%s", e.message);
        }
        return null;
    }

    /* The app, if it has an Ask panel open; its content is not read */
    public static async AskApp? open (DBusConnection bus, string id) {
        if (!DBus.is_name (id) || id.has_prefix (":")) return null;
        try {
            var named = yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                "GetNameOwner", new Variant ("(s)", id), new VariantType ("(s)"), DBusCallFlags.NONE, 500);
            unowned string owner;
            named.get ("(&s)", out owner);
            var app = new AskApp ();
            app.bus = bus;
            app.id = id;
            app.owner = owner;
            var info = new DesktopAppInfo (id + ".desktop");
            app.name = info != null ? info.get_display_name () : id.substring (id.last_index_of_char ('.') + 1);
            try {
                var offered = yield Marble.AssistantApp.describe (bus, new Marble.ToolOwner (id, app.name,
                    info != null && info.get_icon () != null ? info.get_icon ().to_string () : ""),
                    owner, Marble.AssistantApp.ACTIVE_PATH, false, 500);
                if (!offered.available) return null;
                app.offered = offered;
                app.is_private = offered.is_private;
                return app;
            } catch (Error e) {
                debug ("%s: %s", id, e.message);
            }
            var about = yield app.send ("Describe", null, 500);
            if (!about.get_boolean_member ("open")) return null;
            app.system_prompt = about.get_string_member ("system");
            app.is_private = about.get_boolean_member ("private");
            foreach (var node in about.get_array_member ("tools").get_elements ()) {
                var t = node.get_object ();
                app.tools.add (new RemoteTool () {
                    name = t.get_string_member ("name"), description = t.get_string_member ("description"),
                    schema = t.get_string_member ("schema"), reads = t.get_string_member ("tier") == "read"
                });
            }
            return app;
        } catch (Error e) {
            debug ("%s: %s", id, e.message);
            return null;
        }
    }

    private async Json.Object send (string method, Variant? args, int timeout) throws Error {
        var reply = yield bus.call (owner, PATH, INTERFACE, method, args, new VariantType ("(s)"), DBusCallFlags.NO_AUTO_START,
                                    timeout);
        unowned string json;
        reply.get ("(&s)", out json);
        return Json.from_string (json).get_object ();
    }

    /* Reads what the panel shares, for one question */
    public async void read () throws Error {
        if (offered != null) {
            var now = yield offered.get_context ();
            context = word (now, "text");
            var from_ = word (now, "source");
            source = from_ != "" ? from_ : null;
            system_prompt = word (now, "instructions");
            var flag = now.lookup_value ("private", VariantType.BOOLEAN);
            is_private = flag != null && flag.get_boolean ();
            return;
        }
        turn = Uuid.string_random ();
        var shared = yield send ("Read", null, 15000);
        context = shared.get_string_member ("context");
        var from = shared.get_string_member ("source");
        source = from != "" ? from : null;
        is_private = shared.get_boolean_member ("private");
    }

    private static string word (Variant dict, string key) {
        var v = dict.lookup_value (key, VariantType.STRING);
        return v != null ? v.get_string () : "";
    }

    public override Json.Array specs (Marble.ToolSupport support) {
        var array = new Json.Array ();
        foreach (var tool in tools.data) {
            if (support == Marble.ToolSupport.READ_ONLY && !tool.reads) continue;
            try {
                var fn = new Json.Object ();
                fn.set_string_member ("name", PREFIX + tool.name);
                fn.set_string_member ("description", "In %s: %s".printf (name, tool.description));
                fn.set_member ("parameters", Json.from_string (tool.schema));
                var spec = new Json.Object ();
                spec.set_string_member ("type", "function");
                spec.set_object_member ("function", fn);
                array.add_object_element (spec);
            } catch (Error e) {
                debug ("%s: %s", tool.name, e.message);
            }
        }
        return array;
    }

    public override bool has (string called) {
        foreach (var tool in tools.data) {
            if (PREFIX + tool.name == called) return true;
        }
        return false;
    }

    public override async string call (string called, string arguments, string question, Marble.TurnState state,
                                       Marble.ToolSupport support, Cancellable? cancel) throws Error {
        ulong stop = 0;
        // The app is told to stop, and then answers; a card that was waiting counts as a no
        if (cancel != null) stop = cancel.connect (() => bus.call.begin (owner, PATH, INTERFACE, "Cancel", null, null,
                                                                         DBusCallFlags.NO_AUTO_START, -1));
        try {
            var said = yield send ("CallTool", new Variant ("(ssss^asbu)", turn, called.substring (PREFIX.length), arguments,
                question, state.sources, state.holds_private, (uint) support), int.MAX);
            foreach (var s in said.get_array_member ("sources").get_elements ()) state.taint (s.get_string ());
            if (said.get_boolean_member ("private")) state.hold_private ();
            return said.get_string_member ("text");
        } finally {
            if (stop != 0) cancel.disconnect (stop);
        }
    }
}
