/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * The person's files in the folders they let Orby look in. Searching asks the desktop's file index (localsearch), so only
 * what it indexes is found, and the person's indexing and privacy settings count here too.
 */
class Orby.Files : Marble.GioFiles, Marble.FilesProvider, Marble.FilesSearcher {
    private const string MINER = "org.freedesktop.Tracker3.Miner.Files";
    private const int HITS = 20;

    private Tsparql.SparqlConnection? connection = null;

    public Files (string[] folders) {
        Object (folders: folders);
    }

    /** The folders the person lets Orby look in: their choice, or else the ones files are usually kept in */
    public static string[] chosen_folders (GLib.Settings? settings) {
        string[] result = {};
        if (settings != null && settings.settings_schema.has_key ("folders")) {
            var value = settings.get_value ("folders").get_maybe ();
            if (value != null) {
                foreach (var folder in value.get_strv ()) {
                    if (Path.is_absolute (folder) && folder != "/") result += folder;
                }
                return result;
            }
        }
        UserDirectory[] usual = {
            UserDirectory.DOCUMENTS, UserDirectory.DOWNLOAD, UserDirectory.MUSIC, UserDirectory.PICTURES, UserDirectory.VIDEOS
        };
        foreach (var kind in usual) {
            unowned var folder = Environment.get_user_special_dir (kind);
            // A folder that was removed stands for the whole home: not that
            if (folder != null && folder != Environment.get_home_dir () && FileUtils.test (folder, FileTest.IS_DIR)) result += folder;
        }
        return result;
    }

    private async Tsparql.SparqlConnection index () throws Error {
        if (connection == null) {
            try {
                connection = yield Tsparql.SparqlConnection.bus_new_async (MINER, null, null, null);
            } catch (Error e) {
                debug ("%s", e.message);
                throw new Marble.ToolError.FAILED ("File search is not available: the computer's file index is off.");
            }
        }
        return connection;
    }

    // How a folder may appear in the index: as named, and with links resolved
    private string[] uris () {
        string[] result = {};
        foreach (var folder in folders) {
            result += File.new_for_path (folder).get_uri () + "/";
            var real = Posix.realpath (folder);
            if (real != null && real != folder) result += File.new_for_path (real).get_uri () + "/";
        }
        return result;
    }

    // Each word on its own, all of them wanted. The index reads "or" and its like as instructions even in quotes.
    private static string literally (string words) {
        var parts = new StringBuilder ();
        foreach (var word in words.replace ("\"", " ").split (" ")) {
            if (word != "" && !(word.up () in new string[] { "AND", "OR", "NOT", "NEAR" })) parts.append_printf ("\"%s\" ", word);
        }
        return parts.str.strip ();
    }

    private static DateTime midnight (string day) throws Error {
        var at = new DateTime.from_iso8601 (day + "T00:00:00", new TimeZone.local ());
        if (at == null) throw new Marble.ToolError.BAD_ARGUMENTS ("%s is not a day".printf (day));
        return at;
    }

    public async string search (Marble.FileQuery query, Cancellable? cancel = null) throws Error {
        var conn = yield index ();
        // What the person typed is bound as a value, never written into the query
        var where = new StringBuilder ("?f a nfo:FileDataObject ; nie:url ?url ; nfo:fileName ?name . "
            + "OPTIONAL { ?f nfo:fileLastModified ?modified } ");
        var words = literally (query.words);
        var snippet = "";
        if (words != "" || query.kind != "") where.append ("?f nie:interpretedAs ?c . ");
        if (words != "") {
            where.append ("?c fts:match ~words . ");
            snippet = "(fts:snippet(?c) AS ?snippet)";
        }
        switch (query.kind) {
            case "document": where.append ("?c a nfo:Document . "); break;
            case "image": where.append ("?c a nfo:Image . "); break;
            case "audio": where.append ("?c a nfo:Audio . "); break;
            case "video": where.append ("?c a nfo:Video . "); break;
            case "folder": where.append ("?c a nfo:Folder . "); break;
            default: break;
        }
        var within = query.folder != "" ? new Files ({ resolve (query.folder) }).uris () : uris ();
        string[] places = {};
        for (var i = 0; i < within.length; i++) places += "STRSTARTS (?url, ~folder%d)".printf (i);
        where.append_printf ("FILTER (%s) ", string.joinv (" || ", places));
        if (query.name != "") where.append ("FILTER (CONTAINS (LCASE (?name), LCASE (~name))) ");
        // A bound time loses its type on the way to the index: written out instead, from a day that was checked
        if (query.after != "") where.append_printf ("FILTER (?modified >= \"%s\"^^xsd:dateTime) ", midnight (query.after).format_iso8601 ());
        if (query.before != "") where.append_printf ("FILTER (?modified < \"%s\"^^xsd:dateTime) ", midnight (query.before).format_iso8601 ());

        var statement = conn.query_statement ("SELECT ?url ?name ?modified %s WHERE { %s} ORDER BY DESC (?modified) LIMIT %d"
            .printf (snippet, where.str, HITS * 3), cancel);
        for (var i = 0; i < within.length; i++) statement.bind_string ("folder%d".printf (i), within[i]);
        if (words != "") statement.bind_string ("words", words);
        if (query.name != "") statement.bind_string ("name", query.name);

        var lines = new StringBuilder ();
        var seen = new GenericSet<string> (str_hash, str_equal);
        var more = false;
        var cursor = yield statement.execute_async (cancel);
        while (yield cursor.next_async (cancel)) {
            var path = File.new_for_uri (cursor.get_string (0)).get_path ();
            if (path == null || cursor.get_string (1).has_prefix (".")) continue;
            // Gone since it was indexed, or a link that leads out of the folders
            try {
                resolve (path);
            } catch (Error e) {
                continue;
            }
            if (seen.contains (path)) continue;
            if (seen.length == HITS) {
                more = true;
                break;
            }
            seen.add (path);
            lines.append (path);
            var modified = cursor.get_string (2);
            if (modified != null && modified.length >= 10) lines.append_printf (" (changed %s)", modified.substring (0, 10));
            if (snippet != "") {
                var found = cursor.get_string (3);
                if (found != null) lines.append_printf ("\n    %s", found.strip ().replace ("\n", " "));
            }
            lines.append_c ('\n');
        }
        cursor.close ();
        if (seen.length == 0) lines.append ("Nothing was found. Only files the computer has indexed can be found.\n");
        if (more) lines.append ("There are more; ask more narrowly to see them.\n");
        if (yield indexing ()) lines.append ("Indexing is not finished, so there may be more.\n");
        return lines.str.strip ();
    }

    private async bool indexing () {
        try {
            var bus = yield Bus.get (BusType.SESSION);
            var reply = yield bus.call (MINER, "/org/freedesktop/Tracker3/Miner/Files", "org.freedesktop.Tracker3.Miner",
                                        "GetProgress", null, new VariantType ("(d)"), DBusCallFlags.NO_AUTO_START, 1000);
            return reply.get_child_value (0).get_double () < 1;
        } catch (Error e) {
            return false;
        }
    }

    // A file that is not plain text, such as a PDF, is read from what the index took out of it
    public override async string read (string path, int max_chars) throws Error {
        try {
            return yield base.read (path, max_chars);
        } catch (IOError.NOT_SUPPORTED e) {
            var real = resolve (path);
            var conn = yield index ();
            var statement = conn.query_statement (
                "SELECT ?text WHERE { ?f nie:url ~url ; nie:interpretedAs ?c . ?c nie:plainTextContent ?text } LIMIT 1", null);
            foreach (var name in new string[] { path, real }) {
                statement.bind_string ("url", File.new_for_path (name).get_uri ());
                var cursor = yield statement.execute_async (null);
                if (yield cursor.next_async (null)) return Marble.TerminalText.limit (cursor.get_string (0), max_chars, false);
            }
            throw e;
        }
    }
}

// Opening one of those files in its app
class Orby.OpenFilePack : Marble.ToolPack {
    public override string id { get { return "open-file"; } }
    private string[] folders;

    public OpenFilePack (string[] folders) {
        this.folders = folders;
    }

    private class Open : Marble.Tool {
        public Open (string[] permissions) {
            Object (name: "files.open", description: "Open one of the person's files in its app, by its full path.",
                    schema: "{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"}},\"required\":[\"path\"]}",
                    tier: Marble.ToolTier.ACT, permissions: permissions, immediate: true);
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var wanted = args.get_string_member_with_default ("path", "");
            var files = ctx.capability (permissions[0]) as Files;
            if (files == null) throw new Marble.ToolError.FAILED ("This app cannot open files.");
            var path = files.resolve (wanted);
            var file = File.new_for_path (path);
            var info = file.query_info ("standard::content-type,standard::type,access::can-execute", FileQueryInfoFlags.NONE);
            var type = info.get_content_type () ?? "";
            // Opening is for looking at things: nothing that would run
            if (ContentType.is_a (type, "application/x-desktop") || ContentType.is_a (type, "application/x-executable")
                || (info.get_file_type () != FileType.DIRECTORY && info.get_attribute_boolean (FileAttribute.ACCESS_CAN_EXECUTE))) {
                throw new Marble.ToolError.FAILED ("That is a program, which Orby does not start.");
            }
            var display = Gdk.Display.get_default ();
            yield AppInfo.launch_default_for_uri_async (file.get_uri (), display != null ? display.get_app_launch_context () : null);
            return new Marble.ToolResult (_("Opened %s").printf (Path.get_basename (path)));
        }

        public override string describe (Json.Object args) {
            return _("Open %s").printf (Path.get_basename (args.get_string_member_with_default ("path", "")));
        }
    }

    public override void register_tools (Marble.ToolRegistry registry) throws Marble.ToolError {
        string[] reads = {};
        foreach (var folder in folders) reads += "files:" + folder;
        registry.add (new Open (reads));
    }
}
