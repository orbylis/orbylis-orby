// Pictures the voice overlay in each of its states, for checking it off-screen. Not installed.
int main (string[] args) {
    Gtk.init ();
    Granite.init ();
    var dark = Environment.get_variable ("SHOT_DARK") != null;
    if (dark) Gtk.Settings.get_default ().gtk_interface_color_scheme = Gtk.InterfaceColorScheme.DARK;
    Gtk.Settings.get_default ().gtk_font_name = "Inter 10";
    var css = new Gtk.CssProvider ();
    css.load_from_string (Orby.STYLE + " window.shot { background: #%s; }".printf (dark ? "26292e" : "e8ebf0"));
    Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);

    var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 24) { margin_start = 24, margin_end = 24, margin_top = 24, margin_bottom = 24 };
    Orby.Orb.State[] states = {
        Orby.Orb.State.LISTENING, Orby.Orb.State.THINKING, Orby.Orb.State.SPEAKING, Orby.Orb.State.NEEDS_YOU,
        Orby.Orb.State.DONE
    };
    string[] heard = {
        "", "What’s the weather like tomorrow?", "What’s the weather like tomorrow?", "What’s playing? Then lock the screen.", ""
    };
    string[] said = { "", "", "Rain in the morning, up to 52 °F.", "Allow this to carry on.", "Screen locked." };
    for (var i = 0; i < states.length; i++) {
        var card = new Orby.Card () { valign = Gtk.Align.END };
        card.show_state (states[i]);
        card.orb.level (0.6);
        card.show_heard (heard[i]);
        card.show_said (said[i]);
        row.append (card);
    }
    var window = new Gtk.Window () { child = row, decorated = false };
    window.add_css_class ("shot");
    window.present ();
    var loop = new MainLoop ();
    Timeout.add (1500, () => {
        var paintable = new Gtk.WidgetPaintable (window);
        var snapshot = new Gtk.Snapshot ();
        paintable.snapshot (snapshot, window.get_width (), window.get_height ());
        var texture = window.get_native ().get_renderer ().render_texture (snapshot.free_to_node (), null);
        texture.save_to_png (args[1]);
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
    return 0;
}
