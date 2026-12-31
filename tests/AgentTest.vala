/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// An agent answering: the real orbylis-agent around a stand-in Claude Code that uses Orby's tools over MCP

async void run_checks (string work) throws Error {
    var assistant = new Orby.Assistant ();
    var cards = new GenericArray<Marble.PendingCall> ();
    assistant.runner.card.connect ((call) => cards.add (call));
    var asked_consent = 0;
    assistant.consent_needed.connect ((model, answer) => {
        assert (model.origin == "cloud:anthropic");
        asked_consent++;
        answer (true, true);
    });

    // A question that uses a tool: listed over MCP, run by Orby, with its card
    var said = new StringBuilder ();
    var reply = yield assistant.ask ("turn it up", (piece) => said.append (piece), new Cancellable ());
    assert (assistant.agent.name == "Claude Code");
    assert (asked_consent == 1);
    assert (reply == said.str);
    assert (cards.length == 1 && cards[0].tool.name.has_prefix ("volume."));
    assert (cards[0].state == Marble.CallState.DONE);
    string log;
    FileUtils.get_contents (Path.build_filename (work, "mcp.log"), out log);
    assert ("volume__" in log);
    // Not shared, so the agent is never offered the person's mail, calendar or tasks
    assert (!("mail__" in log) && !("calendar__" in log) && !("tasks__" in log));
    FileUtils.get_contents (Path.build_filename (work, "args"), out log);
    assert (!("--resume" in log));

    // The next question goes on with the same conversation
    yield assistant.ask ("again", (piece) => {}, new Cancellable ());
    FileUtils.get_contents (Path.build_filename (work, "args"), out log);
    assert ("--resume\nsess-1\n" in log);
    // A new conversation does not
    assistant.forget ();
    yield assistant.ask ("once more", (piece) => {}, new Cancellable ());
    FileUtils.get_contents (Path.build_filename (work, "args"), out log);
    assert (!("--resume" in log));

    // An agent that cannot reach its service is said so while it tries
    var told = "";
    var noticed = assistant.notice.connect ((text) => told += text);
    yield assistant.ask ("offline", (piece) => {}, new Cancellable ());
    assert ("cannot reach its service" in told);
    assistant.disconnect (noticed);

    // The tools are gone once the question is answered
    var runtime = Dir.open (Environment.get_user_runtime_dir ());
    string? name;
    while ((name = runtime.read_name ()) != null) assert (!name.has_prefix ("orby-tools-"));

    // Stopping ends the question and the agent
    var stop = new Cancellable ();
    Timeout.add (1500, () => {
        stop.cancel ();
        return Source.REMOVE;
    });
    try {
        yield assistant.ask ("hang", (piece) => {}, stop);
        assert_not_reached ();
    } catch (IOError.CANCELLED e) {
    }

    // An agent that cannot be asked is said so
    new GLib.Settings (Orby.Assistant.APP_ID).set_string ("agent", "opencode");
    try {
        yield assistant.refresh ();
        assert_not_reached ();
    } catch (Orby.AgentError.UNAVAILABLE e) {
        assert ("chatted" in e.message);
    }
}

int main (string[] args) {
    if (args.length == 3 && args[1] == "--mcp") return Orby.ToolServer.pipe (args[2]);
    Intl.setlocale (LocaleCategory.ALL, "");
    var loop = new MainLoop ();
    var failed = false;
    run_checks.begin (args[1], (o, res) => {
        try {
            run_checks.end (res);
        } catch (Error e) {
            stderr.printf ("FAIL: %s\n", e.message);
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    if (!failed) print ("orby agent: all checks passed\n");
    return failed ? 1 : 0;
}
