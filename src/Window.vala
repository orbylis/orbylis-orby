/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

class Orby.Window : Gtk.ApplicationWindow {
    private Assistant assistant;
    private Marble.ModelPicker picker = new Marble.ModelPicker ();
    // In the picker's place when an agent answers: the settings choose it
    private Gtk.Label agent_name = new Gtk.Label ("") { visible = false };
    private Gtk.Box talk = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
    private Gtk.ScrolledWindow scroller = new Gtk.ScrolledWindow () { vexpand = true, hscrollbar_policy = Gtk.PolicyType.NEVER };
    private Gtk.Stack stack = new Gtk.Stack ();
    private Gtk.Entry entry = new Gtk.Entry () { placeholder_text = _("Ask Orby…"), hexpand = true };
    private Granite.Placeholder trouble = new Granite.Placeholder ("");
    private Cancellable? cancel = null;
    // Where the words now arriving go; a card in between starts another
    private Gtk.Label? answer = null;
    // Turns below everything while an answer is coming
    private Gtk.Spinner spinner = new Gtk.Spinner () { halign = Gtk.Align.START, visible = false };
    private Gtk.Box messages = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
    // Says which app Orby is working with, and lets the person take it away
    private Gtk.Box chip = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { halign = Gtk.Align.START, visible = false };
    private Gtk.Label chip_label = new Gtk.Label ("");
    private uint looking = 0;
    private uint following = 0;

    /** The words of the answer so far */
    public signal void said (string so_far);
    /** A typed question has its answer */
    public signal void answered (string reply);
    public signal void talk_wanted ();
    public signal void dictation_wanted ();
    public signal void setup_wanted ();
    public signal void silence_wanted ();

    public Window (Gtk.Application app, Assistant assistant) {
        Object (application: app, title: _("Orby"), default_width: 460, default_height: 640, hide_on_close: true,
                icon_name: "org.orbylis.orby");
        this.assistant = assistant;

        var again = new Gtk.Button.from_icon_name ("list-add-symbolic") { tooltip_text = _("New conversation") };
        again.clicked.connect (start_over);
        var settings = new Gtk.Button.from_icon_name ("preferences-system-symbolic") { tooltip_text = _("Orby settings") };
        settings.clicked.connect (() => open_settings ());
        var title = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        title.append (picker);
        title.append (agent_name);
        var header = new Gtk.HeaderBar () { title_widget = title };
        header.add_css_class (Granite.STYLE_CLASS_FLAT);
        header.pack_start (again);
        header.pack_end (settings);
        // The header is part of the page, so that Stained Glass can show the window as one pane
        set_titlebar (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { visible = false });

        var welcome = new Granite.Placeholder (_("How can I help?")) {
            icon = new ThemedIcon ("org.orbylis.orby"),
            description = _("Ask a question, or have me search the web, check the weather, change the volume or a setting, or open an app.")
        };
        // The cards take their look from Marble's Ask panel style
        talk.add_css_class ("marble-ask");
        talk.valign = Gtk.Align.START;
        talk.append (messages);
        talk.append (spinner);
        scroller.child = talk;
        scroller.vadjustment.changed.connect (follow);
        var settings_button = trouble.append_button (new ThemedIcon ("preferences-desktop-ai"), _("AI Settings"), _("Get a model or check the model service"));
        settings_button.clicked.connect (() => open_settings ());
        stack.add_named (welcome, "welcome");
        stack.add_named (scroller, "talk");
        stack.add_named (trouble, "trouble");

        entry.secondary_icon_name = "go-next-symbolic";
        entry.activate.connect (submit);
        entry.icon_press.connect (() => submit ());
        var bottom = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) { margin_start = 12, margin_end = 12, margin_top = 6, margin_bottom = 12 };
        var leave = new Gtk.Button.from_icon_name ("window-close-symbolic") { tooltip_text = _("Ask without this app") };
        leave.add_css_class (Granite.STYLE_CLASS_FLAT);
        leave.clicked.connect (() => assistant.leave_app ());
        chip.add_css_class ("orby-chip");
        chip.append (chip_label);
        chip.append (leave);
        bottom.append (chip);
        var talk_button = new Gtk.Button.from_icon_name ("audio-input-microphone-symbolic") { tooltip_text = _("Talk to Orby") };
        talk_button.clicked.connect (() => talk_wanted ());
        var type_button = new Gtk.Button.from_icon_name ("input-keyboard-symbolic") {
            tooltip_text = _("Dictate into the app you were in")
        };
        type_button.clicked.connect (() => dictation_wanted ());
        var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        line.append (entry);
        line.append (talk_button);
        line.append (type_button);
        bottom.append (line);
        assistant.notify["app"].connect (show_app);
        // The person may go to another app and come back with the pointer, so look where they went
        notify["is-active"].connect (() => {
            if (looking != 0) Source.remove (looking);
            looking = 0;
            if (is_active || !visible) return;
            looking = Timeout.add (300, () => {
                looking = 0;
                if (cancel == null) assistant.look_around.begin ();
                return Source.REMOVE;
            });
        });

        stack.vexpand = true;
        var page = new Marble.FlatPage ();
        page.append (header);
        page.append (stack);
        page.append (bottom);
        child = page;

        var keys = new Gtk.EventControllerKey () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        keys.key_pressed.connect ((keyval) => {
            if (keyval != Gdk.Key.Escape) return false;
            silence_wanted ();
            // Esc stops the answer first, then puts the window away
            if (cancel != null) cancel.cancel ();
            else close ();
            return true;
        });
        ((Gtk.Widget) this).add_controller (keys);

        picker.picked.connect ((m) => {
            assistant.choose (m);
            picker.set_models (assistant.models, assistant.model, assistant.prefs);
        });
        assistant.runner.card.connect (show_card);
        assistant.notice.connect (show_note);
        assistant.consent_needed.connect ((model, answered) => {
            var sheet = new Marble.ConsentSheet (this, model, _("Orby"), { _("Your questions and what the tools find for you") });
            Assistant.Answer keep = (owned) answered;
            sheet.answered.connect ((agreed, remember) => keep (agreed, remember));
            sheet.present ();
        });
    }

    /** Looks for models again and puts the cursor where the question goes */
    public void wake () {
        entry.grab_focus ();
        if (cancel == null) refresh.begin ();
    }

    private async void refresh () {
        try {
            yield assistant.refresh ();
            show_answerer ();
            if (stack.visible_child_name == "trouble") stack.visible_child_name = messages.get_first_child () == null ? "welcome" : "talk";
        } catch (Marble.ModelsError.NO_MODEL e) {
            show_trouble (_("Get a Model"), _("Orby runs on a model on this computer, a paired one or a cloud provider. Add one in AI Settings."));
        } catch (AgentError e) {
            show_trouble (_("The Agent Is Not Ready"), e.message);
        } catch (Error e) {
            debug ("%s", e.message);
            show_trouble (_("No Model to Ask"), _("The model service did not answer. Check it in AI Settings."));
        }
    }

    private void show_trouble (string title, string description) {
        trouble.title = title;
        trouble.description = description;
        picker.visible = agent_name.visible = false;
        stack.visible_child_name = "trouble";
    }

    private void show_answerer () {
        var by_agent = assistant.agent != null;
        picker.visible = !by_agent;
        agent_name.visible = by_agent;
        if (by_agent) agent_name.label = assistant.agent.name;
        else picker.set_models (assistant.models, assistant.model, assistant.prefs);
    }

    private void open_settings () {
        try {
            AppInfo.launch_default_for_uri ("settings://system/ai/orby", null);
        } catch (Error e) {
            show_note (_("Could not open the settings: %s").printf (e.message));
        }
    }

    private void start_over () {
        // The stopped question finishes on its own; a new one does not wait for it
        if (cancel != null) cancel.cancel ();
        cancel = null;
        spinner.visible = spinner.spinning = false;
        entry.secondary_icon_name = "go-next-symbolic";
        assistant.forget ();
        Gtk.Widget? c;
        while ((c = messages.get_first_child ()) != null) messages.remove (c);
        answer = null;
        stack.visible_child_name = "welcome";
        wake ();
    }

    private void show_app () {
        chip.visible = assistant.app != null;
        if (assistant.app == null) return;
        chip_label.label = _("Working with %s").printf (assistant.app.name);
        chip.tooltip_text = _("Its Ask panel is open. What it shows goes with your question, and Orby can make suggestions there.");
    }

    // The newest words stay in view. Not at once: a move made while the conversation is being measured is lost
    private void follow () {
        if (following != 0) return;
        following = Idle.add (() => {
            following = 0;
            var a = scroller.vadjustment;
            a.value = a.upper - a.page_size;
            return Source.REMOVE;
        });
    }

    private Gtk.Label words (string text, string style) {
        var label = new Gtk.Label (text) {
            wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR, xalign = 0, selectable = true, max_width_chars = 48
        };
        label.add_css_class (style);
        messages.append (label);
        stack.visible_child_name = "talk";
        return label;
    }

    /** Voice needs its speech models before anything can be heard */
    public void offer_voice_setup () {
        present ();
        show_note (_("Voice is not set up yet. Setting it up downloads speech models, which stay on this computer."));
        var button = new Gtk.Button.with_label (_("Set Up Voice")) { halign = Gtk.Align.START };
        button.clicked.connect (() => {
            button.sensitive = false;
            button.label = _("Downloading…");
            setup_wanted ();
        });
        messages.append (button);
    }

    /** Stops the answer that is coming */
    public void stop () {
        if (cancel != null) cancel.cancel ();
    }

    public void show_note (string text) {
        words (text, "orby-note");
        answer = null;
    }

    // Another app's tool is asked about in a dialog of its own when the window is there to hold it
    private void ask_consent (Marble.PendingCall call) {
        new Marble.ConsentDialog (this, call, assistant.runner.gate, assistant.runner.settings).present ();
    }

    private void show_card (Marble.PendingCall call) {
        var dialog = call.tool.owner != null && visible;
        var card = new Marble.ToolCard (call, assistant.runner.gate, assistant.runner.settings, Assistant.APP_ID, dialog);
        if (dialog) {
            var shown = false;
            call.changed.connect (() => {
                if (call.state != Marble.CallState.ASKING || shown) return;
                shown = true;
                ask_consent (call);
            });
            if (call.state == Marble.CallState.ASKING) {
                shown = true;
                ask_consent (call);
            }
        }
        messages.append (card);
        answer = null;
        stack.visible_child_name = "talk";
    }

    private void submit () {
        if (cancel != null) {
            cancel.cancel ();
            return;
        }
        var question = entry.text.strip ();
        if (question == "") return;
        entry.text = "";
        ask.begin (question, (o, res) => {
            var reply = ask.end (res);
            // With no words, there may still be a song waiting to start
            if (reply != null || assistant.runner.has_deferred) answered (reply ?? "");
        });
    }

    /* Asks, showing the question and what comes back; returns the answer's words, or null when there are none */
    public async string? ask (string question) {
        // A question asked while another is answered replaces it
        stop ();
        var reply_so_far = new StringBuilder ();
        var failed = false;
        var mine = new Cancellable ();
        cancel = mine;
        entry.secondary_icon_name = "process-stop-symbolic";
        words (question, "orby-question").halign = Gtk.Align.END;
        answer = null;
        spinner.visible = spinner.spinning = true;
        var had_words = false;
        try {
            var reply = yield assistant.ask (question, (piece) => {
                // Words that arrive after the person started over belong to nothing
                if (mine.is_cancelled ()) return;
                if (answer == null) answer = words ("", "orby-answer");
                had_words = true;
                reply_so_far.append (piece);
                // Written from the whole, since a piece may end in the middle of a date
                var written = Speaker.shown (reply_so_far.str);
                answer.label = written;
                this.said (written);
            }, mine);
            if (reply != null && reply.strip () == "" && !had_words && !mine.is_cancelled ()) show_note (_("The model gave no answer."));
        } catch (IOError.CANCELLED e) {
            failed = true;
            show_note (_("Stopped."));
        } catch (Error e) {
            failed = true;
            show_note (e.message);
        }
        // A question asked after this one was stopped keeps its own spinner
        if (cancel == mine) spinner.visible = spinner.spinning = false;
        if (cancel != mine) return null;
        cancel = null;
        entry.secondary_icon_name = "go-next-symbolic";
        return failed || reply_so_far.len == 0 ? null : reply_so_far.str;
    }
}
