/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * A request made by voice, from the first word to the spoken answer: hear it, type it if that was asked, or else put it
 * to the model and say the answer, showing each step on the overlay. The conversation is the window's own.
 */
class Orby.Voice : Object {
    private Assistant assistant;
    private Window window;
    private Overlay overlay;
    private Hearing? hearing = null;
    private GLib.Settings settings = new GLib.Settings (Assistant.APP_ID);
    private bool answering = false;
    private bool dictate_after = false;
    private int turn = 0;
    // Music is paused while a spoken request is handled, and while anything is said
    private bool in_turn = false;
    private int saying = 0;

    public Speaker speaker { get; private set; default = new Speaker (); }

    public Voice (Gtk.Application app, Assistant assistant, Window window) {
        this.assistant = assistant;
        this.window = window;
        overlay = new Overlay (app);
        overlay.dismissed.connect (stop);
        speaker.level.connect ((value) => overlay.level (value));
        assistant.dictation_wanted.connect (() => dictate_after = true);
        assistant.runner.card.connect (watch);
        assistant.consent_needed.connect (() => need_person ());
        // What Orby has to say about a spoken request is read where the person is looking
        assistant.notice.connect ((text) => {
            if (answering) overlay.show_said (text);
        });
        window.said.connect ((piece) => {
            if (!answering) return;
            overlay.show_said (piece);
        });
    }

    // Leaving the computer is agreed to, and a suggestion accepted, in the window
    private void need_person () {
        if (!answering) return;
        window.present ();
        overlay.show_state (Orb.State.NEEDS_YOU);
    }

    private void watch (Marble.PendingCall call) {
        call.changed.connect (() => {
            if (call.state == Marble.CallState.ASKING) ask_person (call);
            else if (call.state == Marble.CallState.PREPARED) need_person ();
            else if (answering && overlay.state == Orb.State.NEEDS_YOU) overlay.show_state (Orb.State.THINKING);
        });
        if (call.state == Marble.CallState.ASKING) ask_person (call);
        else if (call.state == Marble.CallState.PREPARED) need_person ();
    }

    // Something to allow is allowed on the overlay too, with a click on the same kind of card as in the window
    private void ask_person (Marble.PendingCall call) {
        if (!answering) return;
        overlay.show_asking (new Marble.ToolCard (call, assistant.runner.gate, assistant.runner.settings, Assistant.APP_ID));
    }

    /** Stops listening, answering and speaking */
    public void stop () {
        hush ();
        rest ();
    }

    // The turn is over: what was paused for it goes on, once nothing is being said
    private void rest () {
        in_turn = false;
        if (saying == 0) MediaPack.resume.begin ();
    }

    // As stop (), for when another turn follows at once and the music stays paused
    private void hush () {
        turn++;
        if (hearing != null) hearing.stop ();
        hearing = null;
        if (answering) window.stop ();
        answering = false;
        speaker.stop ();
        overlay.done (0);
    }

    /** The talk key was let go */
    public void release () {
        if (hearing != null) hearing.release ();
    }

    /* Listens to one request and carries it out; held: the talk key is down until release () */
    public async void listen (bool held) {
        // Words being typed are not for Orby
        if (yield Dictation.busy ()) return;
        hush ();
        var mine = turn;
        if (!Dictation.ready ()) {
            rest ();
            window.offer_voice_setup ();
            return;
        }
        yield assistant.look_around ();
        in_turn = true;
        yield MediaPack.hold ();
        // Stopped while the players were pausing
        if (mine != turn) {
            if (!in_turn) MediaPack.resume.begin ();
            return;
        }
        overlay.show_state (Orb.State.LISTENING);
        var ears = new Hearing (new Marble.Myna (Dictation.server_socket ()));
        ears.level.connect ((value) => overlay.level (value));
        hearing = ears;
        string words;
        try {
            words = yield ears.listen (held);
        } catch (IOError.CANCELLED e) {
            return;
        } catch (Error e) {
            if (mine != turn) return;
            warning ("Could not hear: %s", e.message);
            overlay.show_said (_("What you said could not be recognised"));
            overlay.done (3000);
            rest ();
            return;
        }
        if (mine != turn) return;
        hearing = null;
        if (words == "") {
            overlay.done (0);
            rest ();
            return;
        }
        yield take (words);
    }

    /* Carries out words that were said */
    public async void take (string words) {
        var mine = turn;
        if (Dictation.asked_for (words)) {
            yield dictate ();
            return;
        }
        overlay.show_state (Orb.State.THINKING);
        overlay.show_heard (words);
        dictate_after = false;
        answering = true;
        var reply = yield window.ask (words);
        if (mine != turn) return;
        answering = false;
        if (dictate_after) {
            yield dictate ();
            return;
        }
        if (reply == null || reply.strip () == "") {
            // Something went wrong; the window says what. What a tool had ready is still done
            yield start_held ();
            if (mine != turn) return;
            window.present ();
            overlay.done (0);
            rest ();
            return;
        }
        overlay.show_said (Speaker.shown (Speaker.plain (reply)));
        if (settings.get_string ("speak") != "never") {
            overlay.show_state (Orb.State.SPEAKING);
            yield say (reply, true);
            if (mine != turn) return;
            overlay.done ();
        } else {
            yield start_held ();
            if (mine != turn) return;
            overlay.done (8000);
        }
        rest ();
    }

    /* A typed question was answered */
    public async void answered (string reply, bool aloud) {
        if (aloud && reply.strip () != "") yield say (reply, true);
        else yield start_held ();
    }

    // What a tool left until the answer was given, such as starting a song
    private async void start_held () {
        if (!assistant.runner.has_deferred) return;
        yield assistant.runner.start_deferred ();
        yield MediaPack.give_way ();
    }

    /* then_start: this is the answer, and what waited for it starts before anything paused goes on */
    public async void say (string text, bool then_start = false) {
        var mine = turn;
        saying++;
        yield MediaPack.hold ();
        yield speaker.say (text, settings.get_string ("voice"), settings.get_double ("speed"), settings.get_double ("volume"));
        if (then_start && mine == turn) yield start_held ();
        saying--;
        if (saying == 0 && !in_turn) yield MediaPack.resume ();
    }

    /** Types what is said into the field the person was in */
    public async void dictate () {
        hush ();
        var mine = turn;
        if (!Dictation.ready ()) {
            rest ();
            window.offer_voice_setup ();
            return;
        }
        in_turn = true;
        yield MediaPack.hold ();
        var was_shown = window.visible;
        window.visible = false;
        try {
            yield Dictation.start (was_shown ? assistant.last_window : 0);
        } catch (Error e) {
            warning ("Could not start dictation: %s", e.message);
            window.present ();
            window.show_note (_("Dictation could not be started: %s").printf (e.message));
        }
        rest_after_dictation.begin (mine);
    }

    // The music waits until the words have been taken down
    private async void rest_after_dictation (int mine) {
        do {
            Timeout.add (500, rest_after_dictation.callback);
            yield;
        } while (mine == turn && (yield Dictation.busy ()));
        if (mine == turn) rest ();
    }
}
