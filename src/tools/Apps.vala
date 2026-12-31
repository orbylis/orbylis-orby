/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Opens installed apps, by their name. Not addresses or files: an address chosen by a model could carry words away.
class Orby.AppsPack : Marble.ToolPack {
    public override string id { get { return "apps"; } }

    private static bool shown (AppInfo app) {
        if (!app.should_show ()) return false;
        var desktop = app as DesktopAppInfo;
        // The launcher hides these with AI off; Orby is off then anyway
        return desktop == null || app.get_id () != "org.orbylis.orby.desktop";
    }

    /** The app a name stands for: the whole name first, then a name that starts with it, then one that holds it */
    public static AppInfo? find (List<AppInfo> apps, string wanted) {
        var w = wanted.strip ().casefold ();
        if (w == "") return null;
        AppInfo? starts = null, holds = null;
        foreach (unowned var app in apps) {
            if (!shown (app)) continue;
            var name = app.get_display_name ().casefold ();
            if (name == w) return app;
            if (starts == null && name.has_prefix (w)) starts = app;
            if (holds == null && name.contains (w)) holds = app;
        }
        return starts ?? holds;
    }

    private class Listing : Marble.Tool {
        public Listing () {
            Object (name: "apps.list", description: "The names of the installed apps.",
                    schema: "{\"type\":\"object\",\"properties\":{}}", tier: Marble.ToolTier.READ,
                    permissions: new string[] { "apps.list" });
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            string[] names = {};
            foreach (unowned var app in AppInfo.get_all ()) {
                if (shown (app)) names += app.get_display_name ();
            }
            return new Marble.ToolResult (string.joinv ("\n", names));
        }

        public override string describe (Json.Object args) {
            return _("Look at the installed apps");
        }
    }

    private class Open : Marble.Tool {
        public Open () {
            Object (name: "apps.open", description: "Open an installed app, by its name.",
                    schema: "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"}},\"required\":[\"name\"]}",
                    tier: Marble.ToolTier.ACT, permissions: new string[] { "apps.open" }, immediate: true);
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var wanted = args.get_string_member_with_default ("name", "");
            var app = find (AppInfo.get_all (), wanted);
            if (app == null) throw new Marble.ToolError.FAILED ("No installed app is called %s.".printf (wanted));
            var display = Gdk.Display.get_default ();
            app.launch (null, display != null ? display.get_app_launch_context () : null);
            return new Marble.ToolResult (_("Opened %s").printf (app.get_display_name ()));
        }

        public override string describe (Json.Object args) {
            return _("Open %s").printf (args.get_string_member_with_default ("name", ""));
        }
    }

    public override void register_tools (Marble.ToolRegistry registry) throws Marble.ToolError {
        registry.add (new Listing ());
        registry.add (new Open ());
    }
}
