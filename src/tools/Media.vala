/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Music and video players, over MPRIS (org.mpris.MediaPlayer2)
class Orby.MediaPack : Marble.ToolPack {
    public override string id { get { return "media"; } }

    private const string PREFIX = "org.mpris.MediaPlayer2.";
    private const string PATH = "/org/mpris/MediaPlayer2";
    private const string PLAYER = "org.mpris.MediaPlayer2.Player";

    public class Running {
        public string bus_name;
        public string name;
        public string status;
        public string title = "";
        public string artist = "";
        // Paused by Orby, and to go on
        public bool waiting = false;
    }

    private static async Variant fetch (DBusConnection bus, string name, string iface, string property) throws Error {
        var reply = yield bus.call (name, PATH, "org.freedesktop.DBus.Properties", "Get", new Variant ("(ss)", iface, property),
                                    new VariantType ("(v)"), DBusCallFlags.NONE, 2000);
        return reply.get_child_value (0).get_variant ();
    }

    // Players Orby paused to listen or to speak, which go on afterwards. To the tools they are still playing.
    private static GenericArray<string>? held = null;

    private static bool is_held (string bus_name) {
        return held != null && held.find_with_equal_func (bus_name, str_equal);
    }

    private static async void tell (string bus_name, string method) throws Error {
        var bus = yield Bus.get (BusType.SESSION);
        yield bus.call (bus_name, PATH, PLAYER, method, null, null, DBusCallFlags.NONE, 2000);
    }

    /** Pauses whatever is playing, until resume () */
    public static async void hold () {
        if (held == null) held = new GenericArray<string> ();
        try {
            var found = yield players ();
            foreach (var p in found.data) {
                if (p.status != "Playing" || p.waiting) continue;
                // Noted first, so that a resume () that comes while it is pausing sees it
                if (!is_held (p.bus_name)) held.add (p.bus_name);
                yield tell (p.bus_name, "Pause");
            }
        } catch (Error e) {
            debug ("%s", e.message);
        }
    }

    /** Lets what hold () paused go on, unless it has been stopped or started since */
    public static async void resume () {
        if (held == null) return;
        var names = (owned) held;
        held = null;
        foreach (var bus_name in names.data) {
            try {
                var bus = yield Bus.get (BusType.SESSION);
                if ((yield fetch (bus, bus_name, PLAYER, "PlaybackStatus")).get_string () == "Paused") yield tell (bus_name, "Play");
            } catch (Error e) {
                debug ("%s: %s", bus_name, e.message);
            }
        }
    }

    /** Something was started meanwhile: what hold () paused stays paused, so as not to play over it */
    public static async void give_way () {
        if (held == null) return;
        try {
            var found = yield players ();
            foreach (var p in found.data) {
                if (p.status == "Playing" && !p.waiting) {
                    held = null;
                    return;
                }
            }
        } catch (Error e) {
            debug ("%s", e.message);
        }
    }

    /** The players there are, the one that is playing first */
    public static async GenericArray<Running> players () throws Error {
        var bus = yield Bus.get (BusType.SESSION);
        var reply = yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListNames", null,
                                    new VariantType ("(as)"), DBusCallFlags.NONE, 2000);
        var playing = new GenericArray<Running> ();
        var others = new GenericArray<Running> ();
        foreach (var bus_name in reply.get_child_value (0).get_strv ()) {
            if (!bus_name.has_prefix (PREFIX)) continue;
            try {
                var p = new Running () { bus_name = bus_name, name = bus_name.substring (PREFIX.length) };
                p.status = (yield fetch (bus, bus_name, PLAYER, "PlaybackStatus")).get_string ();
                if (p.status == "Paused" && is_held (bus_name)) {
                    p.waiting = true;
                    p.status = "Playing";
                }
                try {
                    p.name = (yield fetch (bus, bus_name, "org.mpris.MediaPlayer2", "Identity")).get_string ();
                } catch (Error e) {
                    debug ("%s: %s", bus_name, e.message);
                }
                var metadata = yield fetch (bus, bus_name, PLAYER, "Metadata");
                var title = metadata.lookup_value ("xesam:title", VariantType.STRING);
                if (title != null) p.title = title.get_string ();
                var artist = metadata.lookup_value ("xesam:artist", VariantType.STRING_ARRAY);
                if (artist != null) p.artist = string.joinv (", ", artist.get_strv ());
                (p.status == "Playing" ? playing : others).add (p);
            } catch (Error e) {
                debug ("%s: %s", bus_name, e.message);
            }
        }
        foreach (var p in others.data) playing.add (p);
        return playing;
    }

    private static string line (Running p) {
        var what = p.title == "" ? "" : p.artist == "" ? ": %s".printf (p.title) : ": %s by %s".printf (p.title, p.artist);
        return "%s (%s)%s".printf (p.name, p.status.down (), what);
    }

    private class Status : Marble.Tool {
        public Status () {
            // Titles come from files and web pages: outside text, though not the person's data
            Object (name: "media.status", description: "What the music and video players are playing.",
                    schema: "{\"type\":\"object\",\"properties\":{}}", tier: Marble.ToolTier.READ,
                    permissions: new string[] { "media.read" }, taint_source: "the music player", public_source: true);
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            string[] lines = {};
            // Held in a variable: walking the data of a passing array would read freed memory
            var found = yield players ();
            foreach (var p in found.data) lines += line (p);
            return new Marble.ToolResult (lines.length == 0 ? "No player is open." : string.joinv ("\n", lines));
        }

        public override string describe (Json.Object args) {
            return _("Look at what is playing");
        }
    }

    // Each has an opposite, so skipping after a look at the player needs no card
    private class Control : Marble.Tool {
        public override bool undoable { get { return true; } }

        public Control () {
            Object (name: "media.control", description: "Play, pause, or skip in the music or video player.",
                    schema: "{\"type\":\"object\",\"properties\":{\"action\":{\"type\":\"string\",\"enum\":[\"play\",\"pause\",\"next\",\"previous\"]}},\"required\":[\"action\"]}",
                    tier: Marble.ToolTier.ACT, permissions: new string[] { "media.write" }, immediate: true);
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var action = args.get_string_member_with_default ("action", "");
            string method;
            switch (action) {
                case "play": method = "Play"; break;
                case "pause": method = "Pause"; break;
                case "next": method = "Next"; break;
                case "previous": method = "Previous"; break;
                default: throw new Marble.ToolError.BAD_ARGUMENTS ("action is play, pause, next or previous");
            }
            var all = yield players ();
            if (all.length == 0) throw new Marble.ToolError.FAILED ("No player is open.");
            var player = all[0];
            // A player held for the conversation starts when Orby is done, not over its voice
            var waiting = is_held (player.bus_name);
            if (action == "pause") {
                // Asked to be quiet: nothing starts again afterwards
                held = null;
                yield tell (player.bus_name, method);
            } else if (action != "play" || !waiting) {
                yield tell (player.bus_name, method);
                // Some players start playing when they skip
                if (waiting) yield tell (player.bus_name, "Pause");
            }
            var result = new Marble.ToolResult ("Told %s to %s.".printf (player.name, action));
            var back = action == "next" ? "Previous" : action == "previous" ? "Next"
                : player.status == "Playing" ? "Play" : "Pause";
            result.undo_data = new Variant ("(ss)", player.bus_name, back);
            switch (action) {
                case "play": result.summary = _("Playing in %s").printf (player.name); break;
                case "pause": result.summary = _("Paused %s").printf (player.name); break;
                case "next": result.summary = _("Skipped ahead in %s").printf (player.name); break;
                default: result.summary = _("Went back in %s").printf (player.name); break;
            }
            return result;
        }

        public override async void undo (Marble.ToolContext ctx, Json.Object args, Marble.ToolResult done) throws Error {
            string bus_name, method;
            done.undo_data.get ("(ss)", out bus_name, out method);
            yield tell (bus_name, method);
        }

        public override string describe (Json.Object args) {
            return _("Control the player");
        }
    }

    public override void register_tools (Marble.ToolRegistry registry) throws Marble.ToolError {
        registry.add (new Status ());
        registry.add (new Control ());
    }
}
