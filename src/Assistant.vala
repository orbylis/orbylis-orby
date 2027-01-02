/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * Everything about a conversation that has no window: the models there are, which one answers, the tools, and asking.
 */
class Orby.Assistant : Object {
    public const string APP_ID = "org.orbylis.orby";

    /** Asked before the first words go to a model that is not on this computer */
    public delegate void Answer (bool agreed, bool remember);
    public signal void consent_needed (Marble.ChatModel model, owned Answer answer);
    /** Something the person should know, such as that the conversation started over */
    public signal void notice (string text);
    /** The person asked, in their own words, to have what they say typed */
    public signal void dictation_wanted ();

    /* The window the person was last in, other than Orby's */
    public uint64 last_window { get; private set; default = 0; }

    public Marble.ModelPrefs prefs { get; private set; }
    public Marble.ToolRunner runner { get; private set; }
    public GenericArray<Marble.ChatModel> models { get; private set; default = new GenericArray<Marble.ChatModel> (); }
    public Marble.ChatModel? model { get; private set; }
    /* The app with its Ask panel open that the person was last in; null when there is none, or they removed it */
    public AskApp? app { get; private set; }
    /* The coding agent that answers in place of a model, when the settings say so */
    public Agent? agent { get; private set; }
    private GLib.Settings? settings = null;

    private Marble.ModelsClient local = new Marble.ModelsClient ();
    // The paired computer each of its models is reached through
    private HashTable<Marble.ChatModel, Marble.ModelsClient> paired = new HashTable<Marble.ChatModel, Marble.ModelsClient> (direct_hash, direct_equal);
    private DesktopSettings desktop = new DesktopSettings ();
    // The apps that offer tools over org.orbylis.AssistantTools1
    private Marble.AssistantTools apps = new Marble.AssistantTools ();
    private bool apps_stale = true;
    // The names registered for them, for the question's tools from the app in use, and those held back until looked for
    private GenericArray<string> provided = new GenericArray<string> ();
    private GenericArray<string> active = new GenericArray<string> ();
    // More tools than this, and a model here is given a way to look for them instead
    private const int MANY_TOOLS = 24;
    // For an installed Mail that does not offer its tools that way yet; stays for one release
    private Mail mail = new Mail ();
    // The tools on the person's own data: not for a model elsewhere unless they allow it
    private string[] personal = {};
    // Those on their files, which come and go with the folders they chose
    private const string[] FILE_TOOLS = { "files.list", "files.read", "files.search", "files.open" };
    private string[] folders = {};
    private bool probed = false;
    // The app the question now running works with
    private AskApp? in_use = null;
    private uint waiting_signal = 0;

    construct {
        prefs = new Marble.ModelPrefs (APP_ID);
        var registry = new Marble.ToolRegistry ();
        try {
            // A supervised account gets no web: the web filter a parent set would not cover it
            if (!supervised ()) registry.add_pack (new Marble.WebPack ());
            registry.add_pack (new WeatherPack ());
            registry.add_pack (new VolumePack ());
            registry.add_pack (new MediaPack ());
            registry.add_pack (new SessionPack ());
            registry.add_pack (new AppsPack ());
            registry.add_pack (new Marble.SettingsPack ());
            registry.add_pack (new TypingPack (() => dictation_wanted ()));
            registry.add_pack (new TimersPack ());
            personal = { "reminder.list" };
        } catch (Marble.ToolError e) {
            error ("A tool was refused: %s", e.message);
        }
        registry.provide ("settings.read", desktop);
        registry.provide ("settings.write", desktop);
        registry.provide ("mail.read", mail);
        registry.provide ("mail.write", mail);
        runner = new Marble.ToolRunner (local, registry, APP_ID) {
            keep_history = true,
            // A song starts once the answer has been said, not over it
            defers = true,
            last_round_prompt = "Answer now with what you have."
        };
        var source = SettingsSchemaSource.get_default ();
        var schema = source != null ? source.lookup (APP_ID, true) : null;
        if (schema != null && schema.has_key ("backend")) {
            settings = new GLib.Settings (APP_ID);
            foreach (var key in new string[] { "backend", "agent", "agent-model" }) {
                settings.changed[key].connect (answerer_changed);
                // Read once, so that changes are told
                settings.get_string (key);
            }
            if (schema.has_key ("folders")) {
                settings.changed["folders"].connect (register_files);
                settings.get_value ("folders");
            }
        }
        register_files ();
        apps.changed.connect (() => apps_stale = true);
    }

    /* Registers what the installed apps offer. Starts an app only the first time, and when it has changed. */
    public async void load_apps () {
        if (!apps_stale) return;
        apps_stale = false;
        GenericArray<Marble.AssistantApp> found;
        try {
            found = yield apps.load ();
        } catch (Error e) {
            debug ("%s", e.message);
            apps_stale = true;
            return;
        }
        var registry = runner.registry;
        foreach (var name in provided.data) registry.remove (name);
        provided = new GenericArray<string> ();
        var mail_offers = false;
        var prefixes = new GenericSet<string> (str_hash, str_equal);
        prefixes.add ("app");
        foreach (var name in registry.names ()) {
            if (!name.has_prefix ("mail.")) prefixes.add (name.split (".")[0]);
        }
        foreach (var app in found.data) {
            if (app.owner.id == "org.orbylis.mail") mail_offers = true;
        }
        register_old_mail (!mail_offers && Mail.installed ());
        foreach (var offers in found.data) {
            var prefix = Marble.AssistantApp.short_name (offers.owner.id);
            // Two apps of the same short name: the second goes by its whole ID
            if (!prefixes.add (prefix)) {
                prefix = offers.owner.id.down ().replace (".", "_").replace ("-", "_");
                prefixes.add (prefix);
            }
            offers.owner.waiting.connect (waiting_in);
            var tools = offers.tools (prefix);
            foreach (var tool in tools.data) {
                try {
                    registry.add (tool);
                    provided.add (tool.name);
                } catch (Marble.ToolError e) {
                    warning ("%s: %s", offers.owner.id, e.message);
                }
            }
        }
    }

    // Mail's tools as Marble's own pack, over the interface Mail had before
    private void register_old_mail (bool wanted) {
        var registry = runner.registry;
        string[] old = { "mail.search", "mail.read_message", "mail.read_thread", "mail.draft_reply", "mail.draft_new" };
        foreach (var name in old) {
            unowned var tool = registry.find (name);
            if (tool != null && tool.owner == null) registry.remove (name);
        }
        var kept = personal;
        personal = {};
        foreach (var name in kept) {
            if (!name.has_prefix ("mail.")) personal += name;
        }
        if (!wanted) return;
        try {
            registry.add_pack (new Marble.MailPack () {
                // Searching, reading and drafting: nothing that changes mail
                exclude = { "mail.label", "mail.mark_read", "mail.move_to_folder", "mail.list_folders" }
            });
            foreach (var name in old) personal += name;
        } catch (Marble.ToolError e) {
            warning ("The mail tools: %s", e.message);
        }
    }

    // Offers what the apps have. With many of them a model here gets a way to look for one instead of all at once
    private void offer_apps (bool allowed) {
        var registry = runner.registry;
        registry.remove (FindAppTools.NAME);
        var hold_back = allowed && agent == null && provided.length > MANY_TOOLS;
        foreach (var name in provided.data) registry.find (name).offered = allowed && !hold_back;
        if (!hold_back) return;
        try {
            registry.add (new FindAppTools (registry, provided));
        } catch (Marble.ToolError e) {
            warning ("Finding app tools: %s", e.message);
        }
    }

    // The tools on the person's files, for the folders they chose
    private void register_files () {
        var registry = runner.registry;
        foreach (var name in FILE_TOOLS) registry.remove (name);
        folders = Files.chosen_folders (settings);
        if (folders.length == 0) return;
        var files = new Files (folders);
        try {
            registry.add_pack (new Marble.FilesPack (folders) {
                // Finding and reading: nothing that changes a file
                provider = files, exclude = { "files.rename", "files.move", "files.trash" }
            });
            registry.add_pack (new OpenFilePack (folders));
        } catch (Marble.ToolError e) {
            warning ("The file tools: %s", e.message);
        }
    }

    /* Whether an agent answers, whatever its state */
    public bool uses_agent () {
        return settings != null && settings.get_string ("backend") == "agent";
    }

    // Another one answers from now on: it has not heard the conversation so far
    private void answerer_changed () {
        var had = model != null;
        model = null;
        agent = null;
        runner.forget ();
        if (had) notice (_("Started over: Orby's model was changed in the settings."));
    }

    // The agent stands among the models as one, so that leaving the computer is asked about the same way
    private async void refresh_agent () throws Error {
        var found = yield Agent.find (settings);
        agent = found;
        found.retrying.connect (() => notice ((found.near
            ? _("%s cannot reach the model on this computer. It is still trying.")
            : _("%s cannot reach its service. It is still trying: check the connection, or stop the question.")).printf (found.name)));
        model = new Marble.ChatModel (found.id, found.name, "chat") {
            origin = found.near ? "local" : "cloud:" + found.vendor.down (), tools = true
        };
        var only = new GenericArray<Marble.ChatModel> ();
        only.add (model);
        models = only;
    }

    private static bool supervised () {
        var dir = Environment.get_variable ("ORBYLIS_AI_POLICY_DIR") ?? "/var/lib/orbylis-family-ai";
        return FileUtils.test (Path.build_filename (dir, ((uint) Posix.getuid ()).to_string ()), FileTest.EXISTS);
    }

    /** How a model is remembered: two computers may have models of the same name */
    public static string key_of (Marble.ChatModel model) {
        return model.origin.has_prefix ("paired:") ? model.origin + "/" + model.id : model.id;
    }

    /** Finds the models there are, and the one to ask */
    public async void refresh () throws Error {
        prefs.reload ();
        if (uses_agent ()) {
            agent = null;
            model = null;
            yield refresh_agent ();
            return;
        }
        agent = null;
        var found = new GenericArray<Marble.ChatModel> ();
        var through = new HashTable<Marble.ChatModel, Marble.ModelsClient> (direct_hash, direct_equal);
        Error? local_error = null;
        try {
            // Held in a variable: walking the data of a passing array would read freed memory
            var here = yield local.list_models ();
            foreach (var m in here.data) found.add (m);
        } catch (Error e) {
            local_error = e;
        }
        // The service's own list already has some paired models in newer versions; ask pairing only when it has none
        var listed = false;
        foreach (var m in found.data) {
            if (m.origin.has_prefix ("paired:")) listed = true;
        }
        if (!listed && !(local_error is Marble.ModelsError.DISABLED)) {
            var computers = yield Marble.PairedModels.discover ();
            foreach (var computer in computers.data) {
                foreach (var m in computer.models.data) {
                    found.add (m);
                    through[m] = computer.client;
                }
            }
        }
        if (found.length == 0) {
            models = found;
            model = null;
            if (local_error != null) throw local_error;
            throw new Marble.ModelsError.NO_MODEL ("No chat model is installed.");
        }

        Marble.ChatModel? pick = null;
        var chosen = prefs.chosen_model ();
        foreach (var m in found.data) {
            if (chosen != null && key_of (m) == chosen && prefs.allows (m)) pick = m;
        }
        // Orby is there to do things, so the default is a model that can use tools
        if (pick == null) {
            try {
                var best = yield local.find_best_chat_model ();
                foreach (var m in found.data) {
                    if (m.is_local && m.tools && m.id == best.id) pick = m;
                }
            } catch (Error e) {
                debug ("%s", e.message);
            }
        }
        // Never a model that leaves this computer unless the person picked it or there is nothing else
        if (pick == null) {
            foreach (var m in found.data) {
                if (pick == null && m.is_local && m.tools && !m.small) pick = m;
            }
        }
        if (pick == null) {
            foreach (var m in found.data) {
                if (pick == null && m.is_local) pick = m;
            }
        }
        models = found;
        paired = through;
        model = pick ?? found[0];
    }

    public void choose (Marble.ChatModel picked) {
        prefs.choose_model (key_of (picked));
        model = picked;
    }

    public void forget () {
        if (agent != null) agent.forget ();
        runner.forget ();
    }

    /*
     * Sees which app the person is in. Call it before Orby's window takes the focus. Nothing of the app's is read.
     */
    public async void look_around () {
        try {
            var bus = yield Bus.get (BusType.SESSION);
            uint64 window;
            var id = yield AskApp.focused (bus, out window);
            // Orby itself in front says nothing about where the person was
            if (id == APP_ID) return;
            if (window != 0) last_window = window;
            app = id != null ? yield AskApp.open (bus, id) : null;
            if (app != null && waiting_signal == 0) {
                waiting_signal = bus.signal_subscribe (null, "org.orbylis.Marble.AskPanel1", "Waiting",
                    "/org/orbylis/Marble/AskPanel", null, DBusSignalFlags.NONE, (c, sender, path, iface, signal_name, parameters) => {
                        if (in_use == null || in_use.owner != sender) return;
                        unowned string title;
                        parameters.get ("(&s)", out title);
                        notice (_("Waiting for you in %s: %s").printf (in_use.name, title));
                    });
            }
        } catch (IOError e) {
            debug ("%s", e.message);
        }
    }

    public void leave_app () {
        app = null;
    }

    // On this computer or one of the person's own
    private static bool is_near (Marble.ChatModel model) {
        return model.is_local || model.origin.has_prefix ("paired:");
    }

    private void waiting_in (Marble.ToolOwner owner, string title) {
        notice (_("Waiting for you in %s: %s").printf (owner.name, title));
    }

    private static bool sharing () {
        var source = SettingsSchemaSource.get_default ();
        return source != null && source.lookup (APP_ID, true) != null
            && new GLib.Settings (APP_ID).get_boolean ("share-personal-data");
    }

    /*
     * Takes the open panel into the question, if it may go to this model: what it shows goes with the question and its
     * tools join Orby's. Returns the words to add to the system message.
     */
    private async string take_app (Marble.ChatModel asked, StringBuilder visible) {
        runner.remote = null;
        runner.visible_source = null;
        runner.visible_private = false;
        var with = app;
        if (with == null) return "";
        var near = is_near (asked);
        var kept = _("What %s shows stays on your computers, so the answer is without it.").printf (with.name);
        if (!near && with.is_private) {
            notice (kept);
            return "";
        }
        if (!near && !sharing ()) {
            notice (_("What %s shows is not sent to this model. You can allow it in Orby settings.").printf (with.name));
            return "";
        }
        try {
            yield with.read ();
        } catch (Error e) {
            debug ("%s", e.message);
            notice (_("The Ask panel in %s is closed.").printf (with.name));
            app = null;
            return "";
        }
        // An app may only find out that something is private when it reads it
        if (!near && with.is_private) {
            notice (kept);
            return "";
        }
        in_use = with;
        if (with.offered != null) {
            with.offered.owner.waiting.connect (waiting_in);
            var offered = with.offered.tools ("app");
            foreach (var tool in offered.data) {
                try {
                    runner.registry.add (tool);
                    active.add (tool.name);
                } catch (Marble.ToolError e) {
                    debug ("%s", e.message);
                }
            }
        } else {
            runner.remote = with;
        }
        if (with.context != "") {
            runner.visible_private = true;
            runner.visible_source = with.source;
            visible.append (with.source != null
                ? "<outside-text source=\"%s\">\n%s\n</outside-text>".printf (with.source, with.context)
                : "In %s:\n%s".printf (with.name, with.context));
        }
        return "\n\nThe person is working in %s, with its Ask panel open. What they ask may be about what is in it. Tools whose names start with \"app.\" work there; a suggestion or a change made with them appears in %s for the person to accept. %s"
            .printf (with.name, with.name, with.system_prompt);
    }

    private string system_prompt () {
        return ("You are Orby, the assistant of this computer, which runs Orbylis Desktop. It is now %s. Answer briefly and "
            + "in plain words. Use a tool when it can answer or do what is asked, and say what you did. Search the web for "
            + "anything recent or that you are not sure of. Never claim to have done something no tool did.")
            .printf (new DateTime.now_local ().format ("%A %-d %B %Y, %H:%M"));
    }

    // False when the person does not want the words to leave this computer
    private async bool agreed (Marble.ChatModel asked) {
        if (!prefs.allows (asked)) {
            notice (_("Orby is set not to use models that leave this computer."));
            return false;
        }
        if (!prefs.needs_consent (asked)) return true;
        var yes = false;
        SourceFunc resume = agreed.callback;
        consent_needed (asked, (said_yes, remember) => {
            yes = said_yes;
            if (remember) prefs.remember_consent (asked.origin);
            Idle.add ((owned) resume);
        });
        yield;
        return yes;
    }

    /** Asks one question. Returns null when nothing was sent. */
    public async string? ask (string question, Marble.ModelsClient.DeltaFunc on_delta, Cancellable cancel) throws Error {
        if (model == null) yield refresh ();
        yield load_apps ();
        var asked = model;
        if (!asked.is_local && !(yield agreed (asked))) return null;
        if (!probed) {
            yield desktop.probe ();
            probed = true;
        }
        // What was read from this computer does not follow the conversation to another one
        if (!asked.is_local && runner.history_holds_private) {
            forget ();
            notice (_("Started over: the earlier conversation held your own data, which stays on this computer."));
        }
        var near = is_near (asked);
        var allowed = near || sharing ();
        mail.near = near;
        runner.local_model = near;
        offer_apps (allowed);
        foreach (var name in personal) runner.registry.find (name).offered = allowed;
        foreach (var name in FILE_TOOLS) {
            unowned var tool = runner.registry.find (name);
            if (tool != null) tool.offered = allowed;
        }
        var visible = new StringBuilder ();
        var about = yield take_app (asked, visible);
        try {
            return yield ask_with (asked, question, about, visible, allowed, on_delta, cancel);
        } finally {
            in_use = null;
            // The tools of the app in use are for this question only
            foreach (var name in active.data) runner.registry.remove (name);
            active = new GenericArray<string> ();
        }
    }

    private async string ask_with (Marble.ChatModel asked, string question, string context, StringBuilder visible, bool allowed,
                                   Marble.ModelsClient.DeltaFunc on_delta, Cancellable cancel) throws Error {
        var about = context;
        if (!allowed) {
            about += "\n\nThis model is not given the person's files, mail, calendar, tasks or reminders. If they ask about them, say that this can be allowed in Orby settings.";
        }
        if (allowed && folders.length > 0) about += "\n\nThe person's folders you may look in: %s".printf (string.joinv (", ", folders));
        if (agent != null) return yield ask_agent (system_prompt () + about, question, visible.str, on_delta, cancel);
        var client = paired[asked] ?? local;
        client.app_id = APP_ID;
        client.consent_given = !asked.is_local;
        runner.client = client;
        return yield runner.run (asked, system_prompt () + about, question, visible.str, on_delta, cancel);
    }

    // The agent runs the loop; its tool calls come back here through the tool server and meet the same policy
    private async string ask_agent (string system, string question, string visible, Marble.ModelsClient.DeltaFunc on_delta,
                                    Cancellable cancel) throws Error {
        runner.begin_turn (question, visible);
        var tools = new ToolServer (runner, cancel);
        try {
            return yield agent.ask (settings, system + "\n\n" + runner.tool_rules (),
                                    visible != "" ? "%s\n\n---\n%s".printf (question, visible) : question,
                                    { FileUtils.read_link ("/proc/self/exe"), "--mcp", tools.path }, on_delta, cancel);
        } finally {
            tools.stop ();
            runner.end_turn ();
        }
    }
}
