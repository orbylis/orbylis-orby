/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Timers and reminders. Another service tells them, so they come with Orby closed too
class Orby.TimersPack : Marble.ToolPack {
    public override string id { get { return "timers"; } }

    private const string UNIT = "orbylis-orby-timers.service";
    private const int64 LONGEST_TIMER = 7 * 24 * 3600;

    private static double number (Json.Object args, string key) {
        if (!args.has_member (key)) return 0;
        var node = args.get_member (key);
        if (node.get_value_type () == typeof (int64)) return node.get_int ();
        if (node.get_value_type () == typeof (double)) return node.get_double ();
        return node.get_value_type () == typeof (string) ? double.parse (node.get_string ()) : 0;
    }

    private static string words (Json.Object args, string key) {
        if (!args.has_member (key) || args.get_member (key).get_value_type () != typeof (string)) return "";
        return args.get_string_member (key).strip ();
    }

    private static string length (int64 seconds) {
        string[] parts = {};
        var hours = seconds / 3600;
        var minutes = seconds % 3600 / 60;
        if (hours > 0) parts += ngettext ("%d hour", "%d hours", (ulong) hours).printf ((int) hours);
        if (minutes > 0) parts += ngettext ("%d minute", "%d minutes", (ulong) minutes).printf ((int) minutes);
        if (seconds % 60 > 0 || parts.length == 0) {
            parts += ngettext ("%d second", "%d seconds", (ulong) (seconds % 60)).printf ((int) (seconds % 60));
        }
        return string.joinv (" ", parts);
    }

    private static string day_and_time (DateTime at) {
        return at.format (_("%A %-d %B at %H:%M"));
    }

    // It is only set when something will tell it
    private static async void schedule (Due due) throws Error {
        Timers.add (due);
        try {
            var systemctl = new Subprocess (SubprocessFlags.NONE, "systemctl", "--user", "enable", "--now", UNIT);
            yield systemctl.wait_check_async ();
        } catch (Error e) {
            debug ("%s", e.message);
            Timers.remove (due.id);
            throw new Marble.ToolError.FAILED ("The service that would tell the person could not be started, so nothing was set.");
        }
    }

    private static Marble.ToolResult set_up (Due due, string said) {
        var result = new Marble.ToolResult ("%s (id %s)".printf (said, due.id));
        result.summary = said;
        result.undo_data = new Variant.string (due.id);
        return result;
    }

    private abstract class Setting : Marble.Tool {
        public override bool undoable { get { return true; } }

        public override async void undo (Marble.ToolContext ctx, Json.Object args, Marble.ToolResult done) throws Error {
            Timers.remove (done.undo_data.get_string ());
        }
    }

    private class Start : Setting {
        public Start () {
            Object (name: "timer.start", description: "Start a countdown timer. Give hours, minutes or seconds.",
                    schema: "{\"type\":\"object\",\"properties\":{\"hours\":{\"type\":\"number\"},\"minutes\":{\"type\":\"number\"},\"seconds\":{\"type\":\"number\"},\"label\":{\"type\":\"string\"}}}",
                    tier: Marble.ToolTier.ACT, permissions: new string[] { "timers.write" }, immediate: true);
        }

        private static int64 asked (Json.Object args) {
            return (int64) Math.round (number (args, "hours") * 3600 + number (args, "minutes") * 60 + number (args, "seconds"));
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var seconds = asked (args);
            if (seconds < 1 || seconds > LONGEST_TIMER) {
                throw new Marble.ToolError.BAD_ARGUMENTS ("A timer is from a second to a week; set a reminder for longer");
            }
            var due = new Due () {
                id = Uuid.string_random ().substring (0, 8), at = get_real_time () / 1000000 + seconds,
                text = words (args, "label"), timer = true
            };
            yield schedule (due);
            return set_up (due, _("Timer set for %s").printf (length (seconds)));
        }

        public override string describe (Json.Object args) {
            return _("Start a timer for %s").printf (length (asked (args)));
        }
    }

    private class Remind : Setting {
        public Remind () {
            Object (name: "reminder.set", description: "Remind the person of something at a time, given as local YYYY-MM-DDTHH:MM.",
                    schema: "{\"type\":\"object\",\"properties\":{\"at\":{\"type\":\"string\"},\"text\":{\"type\":\"string\"}},\"required\":[\"at\",\"text\"]}",
                    tier: Marble.ToolTier.ACT, permissions: new string[] { "timers.write" }, immediate: true);
        }

        private static DateTime? asked (Json.Object args) {
            var at = words (args, "at").replace (" ", "T");
            if (!Regex.match_simple ("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2})?$", at)) return null;
            return new DateTime.from_iso8601 (at.length == 16 ? at + ":00" : at, new TimeZone.local ());
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var at = asked (args);
            var text = words (args, "text");
            if (at == null) throw new Marble.ToolError.BAD_ARGUMENTS ("at is a day and time, as YYYY-MM-DDTHH:MM");
            if (text == "") throw new Marble.ToolError.BAD_ARGUMENTS ("text is missing");
            if (at.to_unix () <= get_real_time () / 1000000) throw new Marble.ToolError.BAD_ARGUMENTS ("That time has passed");
            var due = new Due () { id = Uuid.string_random ().substring (0, 8), at = at.to_unix (), text = text };
            yield schedule (due);
            return set_up (due, _("Reminder set for %s: %s").printf (day_and_time (at), text));
        }

        public override string describe (Json.Object args) {
            var at = asked (args);
            return at == null ? _("Set a reminder") : _("Remind you on %s: %s").printf (day_and_time (at), words (args, "text"));
        }
    }

    // What a reminder says is the person's own, like their tasks
    private class Listing : Marble.Tool {
        public Listing () {
            Object (name: "reminder.list", description: "The timers and reminders that are waiting, with their ids.",
                    schema: "{\"type\":\"object\",\"properties\":{}}", tier: Marble.ToolTier.READ,
                    permissions: new string[] { "tasks.read" });
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var lines = new StringBuilder ();
            // Kept in a variable: walking the data of a passing array would read freed memory
            var waiting = Timers.load ();
            foreach (var due in waiting.data) {
                var left = due.at - get_real_time () / 1000000;
                lines.append_printf ("%s: %s %s, %s\n", due.id, due.timer ? "timer" : "reminder", due.text,
                                     due.timer && left > 0 ? "%s left".printf (length (left)) : due.when ().format ("%A %-d %B %H:%M"));
            }
            return new Marble.ToolResult (lines.len == 0 ? "None are waiting." : lines.str.strip ());
        }

        public override string describe (Json.Object args) {
            return _("Look at your timers and reminders");
        }
    }

    private class Cancel : Marble.Tool {
        public override bool undoable { get { return true; } }

        public Cancel () {
            Object (name: "reminder.cancel", description: "Cancel a timer or reminder by its id.",
                    schema: "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\"}},\"required\":[\"id\"]}",
                    tier: Marble.ToolTier.ACT, permissions: new string[] { "timers.write" }, immediate: true);
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var due = Timers.remove (words (args, "id"));
            if (due == null) throw new Marble.ToolError.FAILED ("Nothing is waiting with that id.");
            var result = new Marble.ToolResult (due.timer ? _("Cancelled the timer") : _("Cancelled the reminder"));
            result.summary = result.text;
            result.undo_data = new Variant ("(sxsb)", due.id, due.at, due.text, due.timer);
            return result;
        }

        public override async void undo (Marble.ToolContext ctx, Json.Object args, Marble.ToolResult done) throws Error {
            string id, text;
            int64 at;
            bool timer;
            done.undo_data.get ("(sxsb)", out id, out at, out text, out timer);
            yield schedule (new Due () { id = id, at = at, text = text, timer = timer });
        }

        public override string describe (Json.Object args) {
            return _("Cancel a timer or reminder");
        }
    }

    public override void register_tools (Marble.ToolRegistry registry) throws Marble.ToolError {
        registry.add (new Start ());
        registry.add (new Remind ());
        registry.add (new Listing ());
        registry.add (new Cancel ());
    }
}
