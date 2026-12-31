// Asks the window some questions and saves a picture of it, for checking it off-screen. Not installed.
int main (string[] args) {
    Gtk.init ();
    Granite.init ();
    if (Environment.get_variable ("SHOT_DARK") != null) Gtk.Settings.get_default ().gtk_interface_color_scheme = Gtk.InterfaceColorScheme.DARK;
    Gtk.Settings.get_default ().gtk_font_name = "Inter 10";
    var loop = new MainLoop ();
    var app = new Gtk.Application ("org.orbylis.orby.shot", ApplicationFlags.NON_UNIQUE);
    try {
        app.register ();
    } catch (Error e) {
        error (e.message);
    }
    var css = new Gtk.CssProvider ();
    css.load_from_string (".orby-question { background: alpha(@accent_color, 0.18); border-radius: 12px; padding: 8px 12px; } .orby-answer { padding: 0 4px; }");
    Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
    var assistant = new Orby.Assistant ();
    assistant.runner.log_func = null;
    var window = new Orby.Window (app, assistant);
    window.present ();
    window.wake ();
    var questions = Environment.get_variable ("SHOT_ASK") ?? "";
    Timeout.add (500, () => {
        ask_all.begin (window, questions.split ("|"));
        return Source.REMOVE;
    });
    Timeout.add_seconds (6, () => {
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

async void ask_all (Orby.Window window, owned string[] questions) {
    foreach (var q in questions) yield window.ask (q);
}
