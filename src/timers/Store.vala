/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/* A timer or a reminder: what to say, and when */
class Orby.Due : Object {
    public string id { get; set; default = ""; }
    /* Seconds since 1970 */
    public int64 at { get; set; default = 0; }
    public string text { get; set; default = ""; }
    public bool timer { get; set; default = false; }

    public DateTime when () {
        return new DateTime.from_unix_local (at);
    }
}

/*
 * The timers and reminders that are waiting, in a file that Orby writes and the notifying service reads. The file is only
 * there while something waits, so the service is not started for nothing.
 */
namespace Orby.Timers {
    internal string path () {
        return Path.build_filename (Environment.get_user_state_dir (), "orby", "timers.json");
    }

    internal GenericArray<Due> load () {
        var result = new GenericArray<Due> ();
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path ());
            foreach (var node in parser.get_root ().get_array ().get_elements ()) {
                var o = node.get_object ();
                result.add (new Due () {
                    id = o.get_string_member ("id"), at = o.get_int_member ("at"), text = o.get_string_member ("text"),
                    timer = o.get_boolean_member ("timer")
                });
            }
        } catch (Error e) {
            if (!(e is FileError.NOENT)) warning ("Timers: %s", e.message);
        }
        result.sort_with_data ((a, b) => a.at < b.at ? -1 : a.at > b.at ? 1 : 0);
        return result;
    }

    private void save (GenericArray<Due> all) throws Error {
        if (all.length == 0) {
            if (FileUtils.unlink (path ()) != 0 && errno != Posix.ENOENT) throw new IOError.FAILED (strerror (errno));
            return;
        }
        var b = new Json.Builder ();
        b.begin_array ();
        foreach (var due in all.data) {
            b.begin_object ();
            b.set_member_name ("id").add_string_value (due.id);
            b.set_member_name ("at").add_int_value (due.at);
            b.set_member_name ("text").add_string_value (due.text);
            b.set_member_name ("timer").add_boolean_value (due.timer);
            b.end_object ();
        }
        b.end_array ();
        var generator = new Json.Generator ();
        generator.root = b.get_root ();
        // Replaced whole: a reader never sees half of it
        FileUtils.set_contents_full (path (), generator.to_data (null), -1, FileSetContentsFlags.CONSISTENT, 0600);
    }

    // Both programs change the file, one at a time
    private int lock_file () throws Error {
        DirUtils.create_with_parents (Path.get_dirname (path ()), 0700);
        var fd = Posix.open (path () + ".lock", Posix.O_CREAT | Posix.O_RDWR, 0600);
        var whole = Posix.Flock () { l_type = Posix.F_WRLCK, l_whence = Posix.SEEK_SET };
        if (fd < 0 || Posix.fcntl (fd, Posix.F_SETLKW, ref whole) != 0) {
            throw new IOError.FAILED ("Timers: %s".printf (strerror (errno)));
        }
        return fd;
    }

    internal void add (Due due) throws Error {
        var fd = lock_file ();
        try {
            var all = load ();
            all.add (due);
            save (all);
        } finally {
            Posix.close (fd);
        }
    }

    /* Returns what was taken out, or null when nothing has this id */
    internal Due? remove (string id) throws Error {
        var fd = lock_file ();
        try {
            var all = load ();
            for (var i = 0; i < all.length; i++) {
                if (all[i].id != id) continue;
                var due = all[i];
                all.remove_index (i);
                save (all);
                return due;
            }
            return null;
        } finally {
            Posix.close (fd);
        }
    }
}
