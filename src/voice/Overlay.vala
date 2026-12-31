/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

namespace Orby {
    /* How Orby looks, in its window and over the desktop */
    public const string STYLE = """
            .orby-question { background: alpha(@accent_color, 0.18); border-radius: 12px; padding: 8px 12px; }
            .orby-answer { padding: 0 4px; }
            .orby-note { opacity: 0.7; font-size: 0.92em; }
            .orby-overlay { background: none; box-shadow: none; }
            .orby-card { background: alpha(@window_bg_color, 0.97); color: @window_fg_color; border-radius: 24px;
                         padding: 12px 18px 14px; border: 1px solid alpha(@window_fg_color, 0.18); }
            .orby-state { color: @accent_color; font-weight: 600; font-size: 0.92em; }
            .orby-card.orby-needs-you .orby-state { color: #cc7a00; }
            .orby-heard { opacity: 0.65; font-size: 0.92em; }
            .orby-said { font-size: 1.15em; }
            .orby-hint { opacity: 0.5; font-size: 0.8em; margin-top: 8px; }
            .orby-chip { background: alpha(@accent_color, 0.12); border-radius: 999px; padding: 0 2px 0 10px; font-size: 0.92em; }
        """;
}

/*
 * The orb: the icon come alive. A sphere with sound bars, a tilted ring with a moon going round it, and around them
 * ticks, rings and arcs that say what Orby is doing. Drawn on a 520 by 400 sheet, shown at half that.
 */
class Orby.Orb : Gtk.Widget {
    public enum State { LISTENING, THINKING, SPEAKING, NEEDS_YOU, DONE }

    private const int WIDTH = 260;
    private const int HEIGHT = 200;
    private const double X = 260;
    private const double Y = 200;
    private const double TAU = 2 * Math.PI;
    private const uint BLUE = 0x3689e6;
    private const uint PURPLE = 0x7239b3;
    private const uint MINT = 0x43d6b5;
    private const uint AMBER = 0xf9a100;

    private State _state = State.LISTENING;
    private double shown = 0;
    private double wanted = 0;
    private int64 started = 0;
    private uint tick = 0;

    public State state {
        get { return _state; }
        set {
            _state = value;
            wanted = 0;
            queue_draw ();
        }
    }

    construct {
        set_size_request (WIDTH, HEIGHT);
        halign = Gtk.Align.CENTER;
    }

    public void level (double value) {
        wanted = value;
        queue_draw ();
    }

    private bool still () {
        return !get_settings ().gtk_enable_animations;
    }

    public override void map () {
        base.map ();
        tick = add_tick_callback ((widget, clock) => {
            if (started == 0) started = clock.get_frame_time ();
            shown += (wanted - shown) * 0.3;
            queue_draw ();
            return Source.CONTINUE;
        });
    }

    public override void unmap () {
        if (tick != 0) remove_tick_callback (tick);
        tick = 0;
        base.unmap ();
    }

    private static void paint (Cairo.Context cr, uint rgb, double alpha = 1) {
        cr.set_source_rgba (((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0, alpha);
    }

    private static void stop_at (Cairo.Pattern pattern, double offset, uint rgb) {
        pattern.add_color_stop_rgb (offset, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0);
    }

    private static void arc (Cairo.Context cr, double radius, double from, double length, uint rgb, double width, double alpha) {
        paint (cr, rgb, alpha);
        cr.set_line_width (width);
        cr.new_sub_path ();
        cr.arc (X, Y, radius, from, from + length);
        cr.stroke ();
    }

    // Half of the tilted ring, and the moon when it is on that half
    private void orbit (Cairo.Context cr, double time, bool front) {
        var amber = _state == State.NEEDS_YOU;
        cr.save ();
        cr.translate (X, Y);
        cr.rotate (-0.31);
        var colors = new Cairo.Pattern.linear (-150, 0, 150, 0);
        stop_at (colors, 0, amber ? AMBER : 0x89ffdd);
        stop_at (colors, 0.55, amber ? AMBER : 0xcd9ef7);
        stop_at (colors, 1, amber ? AMBER : 0xfe9ab8);
        cr.save ();
        cr.scale (138, 44);
        cr.arc (0, 0, 1, front ? 0 : Math.PI, front ? Math.PI : TAU);
        // Drawn with an even line: the stretch is for the shape only
        cr.restore ();
        cr.set_source (colors);
        cr.set_line_width (7);
        cr.stroke ();

        var angle = time * (_state == State.THINKING ? 3.2 : 0.9);
        if ((Math.sin (angle) > 0) == front) {
            cr.arc (138 * Math.cos (angle), 44 * Math.sin (angle), 11, 0, TAU);
            paint (cr, 0xfafafa);
            cr.fill_preserve ();
            paint (cr, PURPLE);
            cr.set_line_width (2);
            cr.stroke ();
        }
        cr.restore ();
    }

    public override void snapshot (Gtk.Snapshot snapshot) {
        var cr = snapshot.append_cairo (Graphene.Rect ().init (0, 0, WIDTH, HEIGHT));
        cr.scale (0.5, 0.5);
        cr.set_line_cap (Cairo.LineCap.ROUND);
        var time = still () ? 1.3 : started == 0 ? 0.0 : (get_frame_clock ().get_frame_time () - started) / 1000000.0;
        var amber = _state == State.NEEDS_YOU;
        var color = amber ? AMBER : BLUE;
        var loud = still () ? 0.0 : shown.clamp (0, 1);

        double beat;
        if (_state == State.LISTENING || _state == State.SPEAKING) beat = loud;
        else if (amber) beat = 0.5 + 0.5 * Math.sin (time * 2.6);
        else beat = 0.3 + 0.15 * Math.sin (time * 2);
        var radius = 82 * (1 + (_state == State.DONE ? 0 : beat * 0.07));

        // Rings going outwards
        if (_state == State.LISTENING || amber) {
            for (var i = 0; i < 3; i++) {
                var out_ = _state == State.LISTENING && !still () ? Math.fmod (time * 0.55 + i / 3.0, 1.0) : i / 3.0;
                arc (cr, radius + 14 + out_ * 84, 0, TAU, color, 2 + beat * 3, (1 - out_) * (0.2 + beat * 0.45));
            }
        }

        // Ticks, which rise with the voice
        for (var i = 0; i < 72; i++) {
            var angle = i / 72.0 * TAU + time * 0.12;
            var on = 0.0;
            if (_state == State.SPEAKING) on = Math.fabs (Math.sin (i * 0.55 + time * 7)) * beat;
            else if (_state == State.LISTENING) on = Math.fabs (Math.sin (i * 1.7 + time * 4)) * beat * 0.5;
            paint (cr, color, 0.25 + on * 0.7);
            cr.set_line_width (2.5);
            cr.move_to (X + Math.cos (angle) * (radius + 18), Y + Math.sin (angle) * (radius + 18));
            cr.line_to (X + Math.cos (angle) * (radius + 24 + on * 40), Y + Math.sin (angle) * (radius + 24 + on * 40));
            cr.stroke ();
        }

        if (_state == State.THINKING) {
            arc (cr, radius + 36, time * 2.4, 1.7, BLUE, 5, 0.9);
            arc (cr, radius + 36, time * 2.4 + Math.PI, 1, PURPLE, 5, 0.7);
            arc (cr, radius + 52, -time * 1.6, 2.2, BLUE, 3, 0.5);
            arc (cr, radius + 66, time * 0.9, 0.8, MINT, 3, 0.6);
        }

        orbit (cr, time, false);

        var body = new Cairo.Pattern.radial (X, Y - radius * 0.75, 4, X, Y - radius * 0.3, radius * 1.5);
        stop_at (body, 0, amber ? 0xffe16b : 0x8cd5ff);
        stop_at (body, 0.26, amber ? 0xffc247 : 0x64baff);
        stop_at (body, 0.66, amber ? 0xf37329 : BLUE);
        stop_at (body, 1, amber ? 0xcc3b02 : 0x0d52bf);
        cr.set_source (body);
        cr.arc (X, Y, radius, 0, TAU);
        cr.fill ();

        paint (cr, 0xffffff);
        if (_state == State.DONE) {
            cr.set_line_width (13);
            cr.set_line_join (Cairo.LineJoin.ROUND);
            cr.move_to (X - 32, Y + 2);
            cr.line_to (X - 9, Y + 25);
            cr.line_to (X + 34, Y - 22);
            cr.stroke ();
        } else {
            cr.set_line_width (11);
            const int[] HEIGHTS = { 8, 26, 44, 26, 8 };
            for (var i = 0; i < HEIGHTS.length; i++) {
                var stretch = 1.0;
                if (_state == State.LISTENING || _state == State.SPEAKING) {
                    stretch = 0.45 + Math.fabs (Math.sin (time * (6 + i) + i * 1.9)) * beat;
                } else if (_state == State.THINKING) {
                    stretch = 0.55 + 0.45 * Math.sin (time * 5 - i * 0.9);
                }
                cr.move_to (X + (i - 2) * 19, Y - HEIGHTS[i] * stretch / 1.4);
                cr.line_to (X + (i - 2) * 19, Y + HEIGHTS[i] * stretch / 1.4);
                cr.stroke ();
            }
        }

        orbit (cr, time, true);

        // With no movement, the voice is shown as a bar
        if (still () && (_state == State.LISTENING || _state == State.SPEAKING)) {
            paint (cr, color, 0.9);
            cr.rectangle (X - 60, 2 * HEIGHT - 16, 120 * double.max (0.05, shown), 8);
            cr.fill ();
        }
    }
}

/* What the overlay shows: the orb, what Orby is doing, the words heard and said, and anything to allow */
class Orby.Card : Gtk.Box {
    public Orb orb { get; private set; default = new Orb (); }
    private Gtk.Label doing = new Gtk.Label ("");
    private Gtk.Label heard = new Gtk.Label ("") { wrap = true, max_width_chars = 40, justify = Gtk.Justification.CENTER };
    private Gtk.Label said = new Gtk.Label ("") {
        wrap = true, max_width_chars = 34, lines = 6, ellipsize = Pango.EllipsizeMode.START,
        justify = Gtk.Justification.CENTER
    };
    // The tool card that waits, when there is one
    private Gtk.Box asking = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { margin_top = 8 };

    construct {
        orientation = Gtk.Orientation.VERTICAL;
        spacing = 4;
        width_request = 340;
        add_css_class ("orby-card");
        doing.add_css_class ("orby-state");
        heard.add_css_class ("orby-heard");
        said.add_css_class ("orby-said");
        // The tool card takes its look from Marble's Ask panel style
        asking.add_css_class ("marble-ask");
        var hint = new Gtk.Label (_("Click to stop"));
        hint.add_css_class ("orby-hint");
        foreach (var widget in new Gtk.Widget[] { orb, doing, heard, said, asking, hint }) append (widget);
        asking.visible = heard.visible = said.visible = false;
        show_state (Orb.State.LISTENING);
    }

    public void show_state (Orb.State state) {
        orb.state = state;
        switch (state) {
        case Orb.State.LISTENING: doing.label = _("Listening"); break;
        case Orb.State.THINKING: doing.label = _("Thinking"); break;
        case Orb.State.SPEAKING: doing.label = _("Speaking"); break;
        case Orb.State.NEEDS_YOU: doing.label = _("Needs you"); break;
        default: doing.label = _("Done"); break;
        }
        if (state == Orb.State.NEEDS_YOU) add_css_class ("orby-needs-you");
        else remove_css_class ("orby-needs-you");
        if (state != Orb.State.NEEDS_YOU) show_asking (null);
    }

    /* Whether a place on this card is on what waits to be allowed: a near miss there must not stop Orby */
    public bool on_asking (double x, double y) {
        var hit = pick (x, y, Gtk.PickFlags.DEFAULT);
        return hit != null && (hit == asking || hit.is_ancestor (asking));
    }

    public void show_asking (Gtk.Widget? card) {
        Gtk.Widget? old;
        while ((old = asking.get_first_child ()) != null) asking.remove (old);
        if (card != null) asking.append (card);
        asking.visible = card != null;
    }

    public void forget_words () {
        heard.label = said.label = "";
        heard.visible = said.visible = false;
    }

    public void show_heard (string text) {
        heard.label = "“%s”".printf (text);
        heard.visible = text != "";
    }

    public void show_said (string text) {
        said.label = text;
        said.visible = text != "";
    }
}

/*
 * The card floating over the desktop while Orby works by voice. It never takes the keyboard, so dictation and the window
 * the person was in are not disturbed. A click stops Orby.
 */
class Orby.Overlay : Gtk.Window {
    private Card card = new Card ();
    private uint fading = 0;

    /** The person clicked it: stop listening, answering or speaking */
    public signal void dismissed ();

    public Orb.State state { get { return card.orb.state; } }

    public Overlay (Gtk.Application app) {
        Object (application: app, decorated: false, resizable: false, title: _("Orby"));
    }

    construct {
        add_css_class ("orby-overlay");
        child = card;
        var click = new Gtk.GestureClick ();
        click.released.connect ((presses, x, y) => {
            if (!card.on_asking (x, y)) dismissed ();
        });
        card.add_controller (click);

        // Only asked on Wayland: elsewhere (the tests' display) there is no such thing
        if (Gdk.Display.get_default ().get_type ().name () == "GdkWaylandDisplay" && GtkLayerShell.is_supported ()) {
            GtkLayerShell.init_for_window (this);
            GtkLayerShell.set_namespace (this, "orby-voice");
            GtkLayerShell.set_layer (this, GtkLayerShell.Layer.OVERLAY);
            GtkLayerShell.set_anchor (this, GtkLayerShell.Edge.BOTTOM, true);
            GtkLayerShell.set_margin (this, GtkLayerShell.Edge.BOTTOM, 72);
            GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.NONE);
        }
    }

    public void show_state (Orb.State state) {
        if (fading != 0) Source.remove (fading);
        fading = 0;
        opacity = 1;
        card.show_state (state);
        if (state == Orb.State.LISTENING) card.forget_words ();
        present ();
    }

    /* Something to allow or refuse, with a click */
    public void show_asking (Gtk.Widget tool_card) {
        show_state (Orb.State.NEEDS_YOU);
        card.show_asking (tool_card);
    }

    public void level (double value) {
        card.orb.level (value);
    }

    public void show_heard (string text) {
        card.show_heard (text);
    }

    public void show_said (string text) {
        card.show_said (text);
    }

    /** Goes away after a moment, so the last words can be read */
    public void done (uint after_milliseconds = 1500) {
        card.show_state (Orb.State.DONE);
        if (fading != 0) Source.remove (fading);
        fading = Timeout.add (after_milliseconds, () => {
            fading = 0;
            visible = false;
            return Source.REMOVE;
        });
    }
}
