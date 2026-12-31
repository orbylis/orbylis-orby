/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

namespace Orby {
    public errordomain AgentError {
        /** The agent cannot be asked: not installed, not signed in or not allowed */
        UNAVAILABLE,
        FAILED
    }
}

/*
 * A coding agent answering in place of a model, run by "orbylis-agent --chat" with no tools but Orby's. The agent keeps
 * the conversation; Orby keeps only its session id.
 */
class Orby.Agent : Object {
    public string id;
    public string name;
    public string vendor;
    // Whether what is said stays on this computer
    public bool near;

    /** The agent cannot reach its model and is trying again */
    public signal void retrying ();

    // Which conversation to go on with
    private string session = "";

    private static string program () {
        return Environment.get_variable ("ORBY_AGENT") ?? "orbylis-agent";
    }

    private static string[] command (string what, GLib.Settings settings) {
        string[] argv = { program (), what };
        var id = settings.get_string ("agent");
        if (id != "") {
            argv += "--agent";
            argv += id;
        }
        var model = settings.get_string ("agent-model");
        if (model != "") {
            argv += "--model";
            argv += model;
        }
        return argv;
    }

    private static Json.Object parse (string text) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) throw new AgentError.FAILED ("Not an answer.");
        return root.dup_object ();
    }

    /** The agent chosen in the settings, if it can be asked */
    public static async Agent find (GLib.Settings settings) throws Error {
        Json.Object info;
        try {
            var process = new Subprocess.newv (command ("--chat-info", settings), SubprocessFlags.STDOUT_PIPE);
            string? output;
            yield process.communicate_utf8_async (null, null, out output, null);
            info = parse (output ?? "");
        } catch (Error e) {
            debug ("%s", e.message);
            throw new AgentError.UNAVAILABLE (_("Coding agents are not available on this computer."));
        }
        if (!info.get_boolean_member ("available")) {
            throw new AgentError.UNAVAILABLE (info.get_string_member ("reason"));
        }
        return new Agent () {
            id = info.get_string_member ("id"), name = info.get_string_member ("name"),
            vendor = info.get_string_member ("vendor"), near = info.get_boolean_member ("near")
        };
    }

    public void forget () {
        session = "";
    }

    /* One question. The tools command is what serves Orby's tools to the agent. */
    public async string ask (GLib.Settings settings, string system, string prompt, string[] tools,
                             Marble.ModelsClient.DeltaFunc on_delta, Cancellable cancel) throws Error {
        var request = new Json.Object ();
        request.set_string_member ("system", system);
        request.set_string_member ("prompt", prompt);
        request.set_string_member ("session", session);
        var parts = new Json.Array ();
        foreach (var part in tools) parts.add_string_element (part);
        request.set_array_member ("tools", parts);
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (request);

        var process = new Subprocess.newv (command ("--chat", settings), SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE);
        // It stops the agent before it goes
        var stop = cancel.connect (() => process.send_signal (Posix.Signal.TERM));
        var answer = new StringBuilder ();
        var done = false;
        var failure = "";
        try {
            var input = process.get_stdin_pipe ();
            yield input.write_all_async (Json.to_string (node, false).data, Priority.DEFAULT, cancel, null);
            yield input.close_async ();
            var output = new DataInputStream (process.get_stdout_pipe ());
            string? line;
            while ((line = yield output.read_line_utf8_async (Priority.DEFAULT, cancel)) != null) {
                var event = parse (line);
                switch (event.get_string_member_with_default ("type", "")) {
                    case "session":
                        session = event.get_string_member_with_default ("id", "");
                        break;
                    case "text":
                        var piece = event.get_string_member_with_default ("text", "");
                        answer.append (piece);
                        on_delta (piece);
                        break;
                    case "retrying":
                        retrying ();
                        break;
                    case "done":
                        done = true;
                        break;
                    case "error":
                        failure = event.get_string_member_with_default ("message", "");
                        break;
                }
            }
            yield process.wait_async (cancel);
        } finally {
            cancel.disconnect (stop);
        }
        cancel.set_error_if_cancelled ();
        if (!done) {
            // A conversation that could not be gone on with must not stop the next question too
            session = "";
            throw new AgentError.FAILED (failure != "" ? failure : _("%s stopped without an answer.").printf (name));
        }
        return answer.str;
    }
}
