/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * The person's mail for Marble's mail pack, asked of Mail itself (org.orbylis.mail.Assistant1), which D-Bus starts
 * without a window when it is not open. There is no way here to send, move or delete.
 */
class Orby.Mail : Object, Marble.MailProvider {
    private const string NAME = "org.orbylis.mail";
    private const string PATH = "/org/orbylis/mail/Assistant";
    private const string INTERFACE = "org.orbylis.mail.Assistant1";
    // The first question may have to start Mail and reach the servers
    private const int TIMEOUT = 90000;

    /* Whether the model being asked is on this computer or a paired one: set for each question */
    public bool near { get; set; default = true; }

    public static bool installed () {
        return new DesktopAppInfo (NAME + ".desktop") != null;
    }

    private async Variant call (string method, Variant args, VariantType? reply) throws Error {
        var bus = yield Bus.get (BusType.SESSION);
        try {
            return yield bus.call (NAME, PATH, INTERFACE, method, args, reply, DBusCallFlags.NONE, TIMEOUT);
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            throw new Marble.ToolError.FAILED ("Mail could not do that: %s".printf (e.message));
        }
    }

    private async Json.Node ask (string method, Variant args) throws Error {
        var reply = yield call (method, args, new VariantType ("(s)"));
        unowned string json;
        reply.get ("(&s)", out json);
        return Json.from_string (json);
    }

    public async GenericArray<Marble.MailSummary> search (string query, int limit) throws Error {
        var found = yield ask ("Search", new Variant ("(su)", query, (uint) int.max (limit, 0)));
        var all = new GenericArray<Marble.MailSummary> ();
        foreach (var node in found.get_object ().get_array_member ("messages").get_elements ()) {
            var m = node.get_object ();
            all.add (new Marble.MailSummary () {
                id = m.get_string_member ("id"), from = m.get_string_member ("from"),
                subject = m.get_string_member ("subject"), date = m.get_string_member ("date"),
                preview = m.get_string_member_with_default ("preview", "")
            });
        }
        if (found.get_object ().get_boolean_member ("incomplete")) {
            all.add (new Marble.MailSummary () { id = "-", subject = "(Not every folder could be searched: there may be more.)" });
        }
        return all;
    }

    private Marble.MailMessage message (Json.Object m) {
        var made = new Marble.MailMessage () {
            id = m.get_string_member ("id"), from = m.get_string_member ("from"), to = m.get_string_member ("to"),
            subject = m.get_string_member ("subject"), date = m.get_string_member ("date"), body = m.get_string_member ("body")
        };
        string[] addresses = {};
        foreach (var a in m.get_array_member ("addresses").get_elements ()) addresses += a.get_string ();
        made.addresses = addresses;
        // What was encrypted for the person stays on their computers, whatever they share otherwise
        if (!near && m.get_boolean_member ("encrypted")) {
            made.body = "(This message is encrypted: only a model on your own computers may read it.)";
        }
        return made;
    }

    public async Marble.MailMessage read_message (string id) throws Error {
        var found = yield ask ("ReadMessage", new Variant ("(s)", id));
        return message (found.get_object ());
    }

    public async GenericArray<Marble.MailMessage> read_thread (string id) throws Error {
        var found = yield ask ("ReadThread", new Variant ("(s)", id));
        var all = new GenericArray<Marble.MailMessage> ();
        foreach (var node in found.get_array ().get_elements ()) all.add (message (node.get_object ()));
        return all;
    }

    public async void open_compose (string to, string cc, string subject, string body, string? reply_to_id) throws Error {
        yield call ("Compose", new Variant ("(sssss)", to, cc, subject, body, reply_to_id ?? ""), null);
    }

    private static Error only_read () {
        return new Marble.ToolError.FAILED ("Orby does not change mail.");
    }

    public async void set_label (string id, string label, bool on) throws Error {
        throw only_read ();
    }

    public async void set_read (string id, bool read) throws Error {
        throw only_read ();
    }

    public async string move_to_folder (string id, string folder) throws Error {
        throw only_read ();
    }
}
