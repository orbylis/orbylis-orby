/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// The default speaker's volume, through WirePlumber's wpctl (the same PipeWire sink the panel's slider moves)
class Orby.VolumePack : Marble.ToolPack {
    public override string id { get { return "volume"; } }

    private const string SINK = "@DEFAULT_AUDIO_SINK@";

    public struct State {
        int level;
        bool muted;
    }

    public static async string wpctl (string[] args) throws Error {
        string[] argv = { "wpctl" };
        foreach (var a in args) argv += a;
        var process = new Subprocess.newv (argv, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        string? output, errors;
        yield process.communicate_utf8_async (null, null, out output, out errors);
        if (!process.get_successful ()) throw new Marble.ToolError.FAILED ("The sound system did not answer: %s".printf ((errors ?? "").strip ()));
        return output ?? "";
    }

    // "Volume: 0.40" or "Volume: 0.40 [MUTED]"
    public static State parse (string text) throws Error {
        var parts = text.strip ().split (" ");
        double value = 0;
        if (parts.length < 2 || !double.try_parse (parts[1], out value)) {
            throw new Marble.ToolError.FAILED ("The volume could not be read.");
        }
        return State () { level = (int) Math.round (value * 100), muted = text.contains ("MUTED") };
    }

    private static async State read () throws Error {
        return parse (yield wpctl ({ "get-volume", SINK }));
    }

    private static async void write (State state) throws Error {
        yield wpctl ({ "set-volume", SINK, "%d%%".printf (state.level) });
        yield wpctl ({ "set-mute", SINK, state.muted ? "1" : "0" });
    }

    private static string describe_state (State s) {
        return s.muted ? _("Volume %d%%, muted").printf (s.level) : _("Volume %d%%").printf (s.level);
    }

    private class Get : Marble.Tool {
        public Get () {
            Object (name: "volume.get", description: "Read the speaker volume and whether it is muted.",
                    schema: "{\"type\":\"object\",\"properties\":{}}", tier: Marble.ToolTier.READ,
                    permissions: new string[] { "audio.read" });
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            return new Marble.ToolResult (describe_state (yield read ()));
        }

        public override string describe (Json.Object args) {
            return _("Look at the volume");
        }
    }

    private class Set : Marble.Tool {
        public override bool undoable { get { return true; } }

        public Set () {
            Object (name: "volume.set",
                    description: "Set the speaker volume (level 0 to 100), change it by a step (change -100 to 100), or mute and unmute.",
                    schema: "{\"type\":\"object\",\"properties\":{\"level\":{\"type\":\"integer\"},\"change\":{\"type\":\"integer\"},\"muted\":{\"type\":\"boolean\"}}}",
                    tier: Marble.ToolTier.ACT, permissions: new string[] { "audio.write" }, immediate: true);
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            if (!args.has_member ("level") && !args.has_member ("change") && !args.has_member ("muted")) {
                throw new Marble.ToolError.BAD_ARGUMENTS ("Say level, change or muted.");
            }
            var before = yield read ();
            var after = before;
            if (args.has_member ("level")) after.level = (int) args.get_int_member ("level");
            else if (args.has_member ("change")) after.level = before.level + (int) args.get_int_member ("change");
            after.level = after.level.clamp (0, 100);
            if (args.has_member ("muted")) after.muted = args.get_boolean_member ("muted");
            // Asking for a level means wanting to hear it
            else if (args.has_member ("level") || args.has_member ("change")) after.muted = false;
            yield write (after);
            var result = new Marble.ToolResult (describe_state (after));
            result.undo_data = new Variant ("(ib)", before.level, before.muted);
            result.summary = result.text;
            return result;
        }

        public override async void undo (Marble.ToolContext ctx, Json.Object args, Marble.ToolResult done) throws Error {
            var before = State ();
            done.undo_data.get ("(ib)", out before.level, out before.muted);
            yield write (before);
        }

        public override string describe (Json.Object args) {
            return _("Change the volume");
        }
    }

    public override void register_tools (Marble.ToolRegistry registry) throws Marble.ToolError {
        registry.add (new Get ());
        registry.add (new Set ());
    }
}
