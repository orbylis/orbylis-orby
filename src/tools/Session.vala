/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Lock the screen and suspend: nothing changes, so neither has anything to undo
class Orby.SessionPack : Marble.ToolPack {
    public override string id { get { return "session"; } }

    private class Act : Marble.Tool {
        public Act (string name, string description) {
            Object (name: name, description: description, schema: "{\"type\":\"object\",\"properties\":{}}",
                    tier: Marble.ToolTier.ACT, permissions: new string[] { "session.write" }, immediate: true);
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            if (name == "screen.lock") {
                var bus = yield Bus.get (BusType.SESSION);
                yield bus.call ("org.gnome.ScreenSaver", "/org/gnome/ScreenSaver", "org.gnome.ScreenSaver", "Lock", null, null,
                                DBusCallFlags.NONE, 5000);
                return new Marble.ToolResult (_("Locked the screen"));
            }
            var system = yield Bus.get (BusType.SYSTEM);
            yield system.call ("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "Suspend",
                               new Variant ("(b)", true), null, DBusCallFlags.NONE, 30000);
            return new Marble.ToolResult (_("Suspending"));
        }

        public override string describe (Json.Object args) {
            return name == "screen.lock" ? _("Lock the screen") : _("Suspend the computer");
        }
    }

    public override void register_tools (Marble.ToolRegistry registry) throws Marble.ToolError {
        registry.add (new Act ("screen.lock", "Lock the screen."));
        registry.add (new Act ("system.suspend", "Put the computer to sleep."));
    }
}
