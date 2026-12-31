/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * Tells the person when a timer or a reminder is due. It runs as a user service so that it does so with Orby closed, and
 * again after logging in; what came due meanwhile is told then.
 */
class Orby.Notifier : Object {
    // How long it sleeps at most: the clock is looked at, so a computer that was suspended is not late by much
    private const int LONGEST_SLEEP = 5;

    private uint waiting = 0;
    private bool telling = false;

    private async void tell (Due due) throws Error {
        var bus = yield Bus.get (BusType.SESSION);
        var hints = new VariantBuilder (new VariantType ("a{sv}"));
        hints.add ("{sv}", "desktop-entry", new Variant.string ("org.orbylis.orby"));
        // It stays until it is dismissed
        hints.add ("{sv}", "urgency", new Variant.byte (2));
        hints.add ("{sv}", "sound-name", new Variant.string ("alarm-clock-elapsed"));
        var title = due.timer ? _("Timer finished") : _("Reminder");
        var body = due.text;
        if (get_real_time () / 1000000 - due.at > 60) {
            var late = _("Was due %s").printf (due.when ().format ("%a %H:%M"));
            body = body == "" ? late : "%s\n%s".printf (body, late);
        }
        yield bus.call ("org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications",
                        "Notify", new Variant ("(susssas@a{sv}i)", _("Orby"), (uint32) 0, "org.orbylis.orby", title,
                        Markup.escape_text (body), new VariantBuilder (new VariantType ("as")), hints.end (), 0),
                        null, DBusCallFlags.NONE, 10000);
    }

    public async void look () {
        if (telling) return;
        telling = true;
        if (waiting != 0) Source.remove (waiting);
        waiting = 0;
        var sleep = LONGEST_SLEEP * 1000;
        // Kept in a variable: walking the data of a passing array would read freed memory
        var all = Timers.load ();
        foreach (var due in all.data) {
            var left = due.at * 1000 - get_real_time () / 1000;
            if (left > 0) {
                sleep = (int) int64.min (sleep, left);
                break;
            }
            try {
                yield tell (due);
                Timers.remove (due.id);
            } catch (Error e) {
                // Kept, and tried again
                warning ("Could not tell: %s", e.message);
            }
        }
        telling = false;
        waiting = Timeout.add (sleep, () => {
            waiting = 0;
            look.begin ();
            return Source.REMOVE;
        });
    }

    public static int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
        Intl.textdomain (GETTEXT_PACKAGE);
        var notifier = new Notifier ();
        FileMonitor? monitor = null;
        try {
            DirUtils.create_with_parents (Path.get_dirname (Timers.path ()), 0700);
            // Something new may be due before the next look
            monitor = File.new_for_path (Timers.path ()).monitor_file (FileMonitorFlags.WATCH_MOVES);
            monitor.changed.connect (() => notifier.look.begin ());
        } catch (Error e) {
            warning ("%s", e.message);
        }
        notifier.look.begin ();
        new MainLoop ().run ();
        return 0;
    }
}
