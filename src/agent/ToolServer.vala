/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * Orby's tools for an agent, over MCP. The agent starts "orbylis-orby --mcp SOCKET", which only passes lines between the
 * agent and this server in the running Orby, so every call meets the same policy and cards as a model's would.
 *
 * The socket is in the person's runtime folder, which sandboxed apps cannot reach, and is there only while a question is
 * being answered.
 */
class Orby.ToolServer : Object {
    private Marble.ToolRunner runner;
    private Cancellable cancel;
    private SocketService service = new SocketService ();
    // MCP names may not contain the dots ours do
    private HashTable<string, string> names = new HashTable<string, string> (str_hash, str_equal);
    private bool closed = false;

    public string path { get; private set; }

    public ToolServer (Marble.ToolRunner runner, Cancellable cancel) throws Error {
        this.runner = runner;
        this.cancel = cancel;
        path = Path.build_filename (Environment.get_user_runtime_dir (), "orby-tools-%s".printf (Uuid.string_random ().substring (0, 13)));
        service.add_address (new UnixSocketAddress (path), SocketType.STREAM, SocketProtocol.DEFAULT, null, null);
        service.incoming.connect ((connection) => {
            serve.begin (connection);
            return true;
        });
        service.start ();
    }

    /** No more calls are taken */
    public void stop () {
        closed = true;
        service.stop ();
        service.close ();
        FileUtils.unlink (path);
    }

    private async void serve (SocketConnection connection) {
        try {
            var input = new DataInputStream (connection.input_stream);
            string? line;
            while ((line = yield input.read_line_utf8_async (Priority.DEFAULT, cancel)) != null) {
                var reply = yield answer (line);
                if (reply != null && !closed) {
                    yield connection.output_stream.write_all_async ((reply + "\n").data, Priority.DEFAULT, cancel, null);
                }
            }
        } catch (Error e) {
            debug ("%s", e.message);
        }
    }

    private static string text_of (Json.Node node) {
        return Json.to_string (node, false);
    }

    private async string? answer (string line) {
        Json.Object request;
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (line);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) return null;
            request = root.dup_object ();
        } catch (Error e) {
            return null;
        }
        // A notification wants no reply
        if (!request.has_member ("id")) return null;
        var method = request.get_string_member_with_default ("method", "");
        var params = request.has_member ("params") && request.get_member ("params").get_node_type () == Json.NodeType.OBJECT
            ? request.get_object_member ("params") : new Json.Object ();

        var reply = new Json.Object ();
        reply.set_string_member ("jsonrpc", "2.0");
        reply.set_member ("id", request.dup_member ("id"));
        var result = new Json.Object ();
        switch (method) {
            case "initialize":
                result.set_string_member ("protocolVersion", params.get_string_member_with_default ("protocolVersion", "2025-06-18"));
                var capabilities = new Json.Object ();
                capabilities.set_object_member ("tools", new Json.Object ());
                result.set_object_member ("capabilities", capabilities);
                var about = new Json.Object ();
                about.set_string_member ("name", "orby");
                about.set_string_member ("version", "1");
                result.set_object_member ("serverInfo", about);
                break;
            case "ping":
                break;
            case "tools/list":
                result.set_array_member ("tools", tools ());
                break;
            case "tools/call":
                var asked = params.get_string_member_with_default ("name", "");
                var name = names[asked] ?? asked;
                var args = params.has_member ("arguments") ? text_of (params.get_member ("arguments")) : "{}";
                var said = closed ? "Not allowed: the question was stopped."
                    : yield runner.call_tool (name, args, Marble.ToolSupport.FULL, cancel);
                var part = new Json.Object ();
                part.set_string_member ("type", "text");
                part.set_string_member ("text", said);
                var content = new Json.Array ();
                content.add_object_element (part);
                result.set_array_member ("content", content);
                break;
            default:
                var error = new Json.Object ();
                error.set_int_member ("code", -32601);
                error.set_string_member ("message", "No such method");
                reply.set_object_member ("error", error);
                break;
        }
        if (!reply.has_member ("error")) reply.set_object_member ("result", result);
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (reply);
        return text_of (node);
    }

    // What a model would be offered, in MCP's shape
    private Json.Array tools () {
        var specs = runner.registry.specs (Marble.ToolSupport.FULL, runner.app_id, runner.settings);
        if (runner.remote != null) {
            var more = runner.remote.specs (Marble.ToolSupport.FULL);
            foreach (var spec in more.get_elements ()) specs.add_element (spec.copy ());
        }
        var list = new Json.Array ();
        foreach (var spec in specs.get_elements ()) {
            var function = spec.get_object ().get_object_member ("function");
            var name = function.get_string_member ("name");
            var listed = name.replace (".", "__");
            names[listed] = name;
            var tool = new Json.Object ();
            tool.set_string_member ("name", listed);
            tool.set_string_member ("description", function.get_string_member_with_default ("description", ""));
            if (function.has_member ("parameters")) {
                tool.set_member ("inputSchema", function.dup_member ("parameters"));
            } else {
                var schema = new Json.Object ();
                schema.set_string_member ("type", "object");
                tool.set_object_member ("inputSchema", schema);
            }
            list.add_object_element (tool);
        }
        return list;
    }

    /** What "orbylis-orby --mcp" does: passes standard input to the socket and its replies to standard output */
    public static int pipe (string socket_path) {
        try {
            var connection = new SocketClient ().connect (new UnixSocketAddress (socket_path));
            new Thread<void> ("replies", () => {
                var buffer = new uint8[65536];
                try {
                    ssize_t got;
                    while ((got = connection.input_stream.read (buffer)) > 0) {
                        if (Posix.write (1, buffer, got) != got) break;
                    }
                } catch (Error e) {
                    debug ("%s", e.message);
                }
                Process.exit (0);
            });
            var buffer = new uint8[65536];
            ssize_t got;
            while ((got = Posix.read (0, buffer, buffer.length)) > 0) {
                connection.output_stream.write_all (buffer[0:got], null);
            }
            return 0;
        } catch (Error e) {
            stderr.printf ("Orby is not answering: %s\n", e.message);
            return 1;
        }
    }
}
