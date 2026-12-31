/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * The person's calendars and task lists for Marble's calendar pack, from Evolution Data Server: the same ones the panel
 * and the Calendar and Tasks apps show.
 */
class Orby.Calendar : Object, Marble.CalendarProvider {
    private const int MAX_LISTED = 60;
    // Free time is looked for in these hours: nobody asks to meet at three in the morning
    private const int DAY_STARTS = 8;
    private const int DAY_ENDS = 20;

    private class Event {
        public int64 start;
        public int64 end;
        public bool all_day;
        public bool busy;
        public string title;
        public string calendar;
    }

    private E.SourceRegistry? registry = null;
    private HashTable<string, ECal.Client> clients = new HashTable<string, ECal.Client> (str_hash, str_equal);

    private async E.SourceRegistry sources () throws Error {
        if (registry == null) registry = yield new E.SourceRegistry (null);
        return registry;
    }

    private async ECal.Client client (E.Source source, ECal.ClientSourceType kind) throws Error {
        var key = "%d %s".printf (kind, source.uid);
        if (clients[key] == null) {
            var made = (ECal.Client) yield ECal.Client.connect (source, kind, 5, null);
            var zone = ICal.Timezone.get_builtin_timezone (new TimeZone.local ().get_identifier ());
            // Times without a zone are this computer's, and repeats are worked out in it
            if (zone != null) made.set_default_timezone (zone);
            clients[key] = made;
        }
        return clients[key];
    }

    /* A time as a model writes it: ISO 8601, with or without a zone, or a date alone */
    private static DateTime parse (string text, out bool day_only) throws Marble.ToolError {
        var value = text.strip ();
        day_only = value.length == 10;
        // GLib wants a T and the seconds, which a model often leaves out
        if (day_only) value += "T00:00:00";
        else if (value.length > 10 && value[10] == ' ') value = value.substring (0, 10) + "T" + value.substring (11);
        if (value.length >= 16 && (value.length == 16 || value[16] != ':')) value = value.substring (0, 16) + ":00" + value.substring (16);
        var time = new DateTime.from_iso8601 (value, new TimeZone.local ());
        if (time == null) {
            throw new Marble.ToolError.BAD_ARGUMENTS ("%s is not a time such as 2027-01-05T14:00 or a date such as 2027-01-05.".printf (text));
        }
        return time.to_local ();
    }

    private static void range (string from, string to, out DateTime start, out DateTime end) throws Marble.ToolError {
        bool from_day, to_day;
        start = parse (from, out from_day);
        end = parse (to, out to_day);
        // A date alone as the end means through that day
        if (to_day) end = end.add_days (1);
        if (end.compare (start) <= 0) throw new Marble.ToolError.BAD_ARGUMENTS ("The end is not after the start.");
    }

    private static int64 seconds (ICal.Time time) {
        if (time.is_date ()) {
            return new DateTime.local (time.get_year (), time.get_month (), time.get_day (), 0, 0, 0).to_unix ();
        }
        unowned ICal.Timezone? zone = time.get_timezone ();
        return (int64) time.as_timet_with_zone (zone);
    }

    private async GenericArray<Event> events (DateTime start, DateTime end) throws Error {
        var all = new GenericArray<Event> ();
        var reg = yield sources ();
        Error? failed = null;
        var read = 0;
        foreach (var source in reg.list_enabled (E.SOURCE_EXTENSION_CALENDAR)) {
            try {
                var calendar = yield client (source, ECal.ClientSourceType.EVENTS);
                var found = new GenericArray<Event> ();
                SourceFunc resume = events.callback;
                var from = start.to_unix ();
                var until = end.to_unix ();
                var name = source.display_name;
                // Working out repeats reads the store, which must not hold up the window
                new Thread<void> ("calendar", () => {
                    calendar.generate_instances_sync ((time_t) from, (time_t) until, null, (component, begins, ends) => {
                        if (component.get_status () == ICal.PropertyStatus.CANCELLED) return true;
                        var transparency = component.get_first_property (ICal.PropertyKind.TRANSP_PROPERTY);
                        var free = transparency != null && (transparency.get_transp () == ICal.PropertyTransp.TRANSPARENT
                            || transparency.get_transp () == ICal.PropertyTransp.TRANSPARENTNOCONFLICT);
                        found.add (new Event () {
                            start = seconds (begins), end = seconds (ends), all_day = begins.is_date (), busy = !free,
                            title = component.get_summary () ?? "", calendar = name
                        });
                        return true;
                    });
                    Idle.add ((owned) resume);
                });
                yield;
                foreach (var event in found.data) all.add (event);
                read++;
            } catch (Error e) {
                // One calendar out of reach does not hide the others
                debug ("%s: %s", source.display_name, e.message);
                failed = e;
            }
        }
        if (read == 0 && failed != null) throw new Marble.ToolError.FAILED ("The calendars could not be read: %s".printf (failed.message));
        all.sort ((a, b) => a.start < b.start ? -1 : (a.start > b.start ? 1 : 0));
        return all;
    }

    private static string when (Event event) {
        var start = new DateTime.from_unix_local (event.start);
        var end = new DateTime.from_unix_local (event.end);
        if (event.all_day) {
            var last = end.add_days (-1);
            return last.to_unix () > event.start
                ? "%s to %s, all day".printf (start.format ("%a %Y-%m-%d"), last.format ("%a %Y-%m-%d"))
                : "%s, all day".printf (start.format ("%a %Y-%m-%d"));
        }
        return "%s to %s".printf (start.format ("%a %Y-%m-%d %H:%M"),
            end.format (start.format ("%F") == end.format ("%F") ? "%H:%M" : "%a %Y-%m-%d %H:%M"));
    }

    public async string list_events (string from, string to) throws Error {
        DateTime start, end;
        range (from, to, out start, out end);
        var found = yield events (start, end);
        if (found.length == 0) return "No events.";
        var text = new StringBuilder ();
        for (var i = 0; i < found.length && i < MAX_LISTED; i++) {
            text.append ("%s: %s (%s)\n".printf (when (found[i]), found[i].title, found[i].calendar));
        }
        if (found.length > MAX_LISTED) text.append ("And %d more.\n".printf (found.length - MAX_LISTED));
        return text.str;
    }

    public async string find_free_time (int minutes, string from, string to) throws Error {
        if (minutes <= 0) throw new Marble.ToolError.BAD_ARGUMENTS ("minutes must be more than zero");
        DateTime start, end;
        range (from, to, out start, out end);
        var found = yield events (start, end);
        var text = new StringBuilder ();
        var listed = 0;
        for (var day = new DateTime.local (start.get_year (), start.get_month (), start.get_day_of_month (), 0, 0, 0);
             day.compare (end) < 0 && listed < 10; day = day.add_days (1)) {
            var at = int64.max (start.to_unix (), day.add_hours (DAY_STARTS).to_unix ());
            var close = int64.min (end.to_unix (), day.add_hours (DAY_ENDS).to_unix ());
            // Events are in order of their start, so the gaps are what lies between them
            foreach (var event in found.data) {
                if (!event.busy || event.end <= at || event.start >= close) continue;
                if (event.start - at >= minutes * 60) listed += gap (text, at, event.start);
                at = int64.max (at, event.end);
            }
            if (close - at >= minutes * 60) listed += gap (text, at, close);
        }
        return text.len > 0 ? "Free, between %d:00 and %d:00:\n%s".printf (DAY_STARTS, DAY_ENDS, text.str)
            : "No free time that long between %d:00 and %d:00.".printf (DAY_STARTS, DAY_ENDS);
    }

    private static int gap (StringBuilder text, int64 from, int64 to) {
        text.append ("%s to %s\n".printf (new DateTime.from_unix_local (from).format ("%a %Y-%m-%d %H:%M"),
                                         new DateTime.from_unix_local (to).format ("%H:%M")));
        return 1;
    }

    public async string list_tasks () throws Error {
        var reg = yield sources ();
        var text = new StringBuilder ();
        var count = 0;
        Error? failed = null;
        var read = 0;
        foreach (var source in reg.list_enabled (E.SOURCE_EXTENSION_TASK_LIST)) {
            try {
                var list = yield client (source, ECal.ClientSourceType.TASKS);
                SList<ECal.Component> found;
                yield list.get_object_list_as_comps ("(not (is-completed?))", null, out found);
                foreach (var task in found) {
                    if (++count > MAX_LISTED) continue;
                    unowned ICal.Component data = task.get_icalcomponent ();
                    var property = data.get_first_property (ICal.PropertyKind.DUE_PROPERTY);
                    var due = "";
                    if (property != null) {
                        var time = property.get_due ();
                        due = ", due " + new DateTime.from_unix_local (seconds (time)).format (time.is_date () ? "%a %Y-%m-%d" : "%a %Y-%m-%d %H:%M");
                    }
                    text.append ("%s%s (%s)\n".printf (data.get_summary () ?? "", due, source.display_name));
                }
                read++;
            } catch (Error e) {
                debug ("%s: %s", source.display_name, e.message);
                failed = e;
            }
        }
        if (read == 0 && failed != null) throw new Marble.ToolError.FAILED ("The task lists could not be read: %s".printf (failed.message));
        if (count > MAX_LISTED) text.append ("And %d more.\n".printf (count - MAX_LISTED));
        return text.len > 0 ? text.str : "No open tasks.";
    }

    private static ICal.Time stamp (DateTime time, bool day_only) {
        if (day_only) {
            var date = new DateTime.utc (time.get_year (), time.get_month (), time.get_day_of_month (), 0, 0, 0);
            return new ICal.Time.from_timet_with_zone ((time_t) date.to_unix (), 1, ICal.Timezone.get_utc_timezone ());
        }
        return new ICal.Time.from_timet_with_zone ((time_t) time.to_unix (), 0, ICal.Timezone.get_utc_timezone ());
    }

    // The calendar or list to add to: the one named, or the default, or the first that can be written
    private async E.Source writable (string extension, ECal.ClientSourceType kind, string name) throws Error {
        var reg = yield sources ();
        var candidates = new GenericArray<E.Source> ();
        var preferred = kind == ECal.ClientSourceType.EVENTS ? reg.default_calendar : reg.default_task_list;
        if (name == "" && preferred != null) candidates.add (preferred);
        foreach (var source in reg.list_enabled (extension)) {
            if (name == "" || source.display_name.casefold () == name.casefold ()) candidates.add (source);
        }
        foreach (var source in candidates.data) {
            try {
                if (!((E.Client) yield client (source, kind)).readonly) return source;
            } catch (Error e) {
                debug ("%s: %s", source.display_name, e.message);
            }
        }
        if (name != "") {
            string[] names = {};
            foreach (var source in reg.list_enabled (extension)) names += source.display_name;
            throw new Marble.ToolError.FAILED ("There is no calendar called %s that can be added to. There are: %s.".printf (name, string.joinv (", ", names)));
        }
        throw new Marble.ToolError.FAILED ("There is nothing that can be added to.");
    }

    private async string create (string extension, ECal.ClientSourceType kind, string name, ICal.Component component) throws Error {
        var source = yield writable (extension, kind, name);
        var store = yield client (source, kind);
        string uid;
        yield store.create_object (component, ECal.OperationFlags.NONE, null, out uid);
        return "%d\n%s\n%s".printf (kind, source.uid, uid);
    }

    public async string add_event (string title, string start, string end, string calendar) throws Error {
        bool start_day, end_day;
        var from = parse (start, out start_day);
        var to = parse (end, out end_day);
        if (start_day != end_day) throw new Marble.ToolError.BAD_ARGUMENTS ("Give both as dates, or both as times.");
        // The end of an all-day event is the day after its last
        if (start_day) to = to.add_days (1);
        if (to.compare (from) <= 0) throw new Marble.ToolError.BAD_ARGUMENTS ("The end is not after the start.");
        var event = new ICal.Component.vevent ();
        event.set_summary (title);
        event.set_dtstart (stamp (from, start_day));
        event.set_dtend (stamp (to, start_day));
        return yield create (E.SOURCE_EXTENSION_CALENDAR, ECal.ClientSourceType.EVENTS, calendar, event);
    }

    public async string add_task (string title, string due) throws Error {
        var task = new ICal.Component.vtodo ();
        task.set_summary (title);
        if (due != "") {
            bool day;
            var time = parse (due, out day);
            task.set_due (stamp (time, day));
        }
        return yield create (E.SOURCE_EXTENSION_TASK_LIST, ECal.ClientSourceType.TASKS, "", task);
    }

    public async void remove_item (string id) throws Error {
        var parts = id.split ("\n");
        if (parts.length != 3) throw new Marble.ToolError.FAILED ("It cannot be found.");
        var reg = yield sources ();
        var source = reg.ref_source (parts[1]);
        if (source == null) throw new Marble.ToolError.FAILED ("The calendar it was in is gone.");
        var store = yield client (source, (ECal.ClientSourceType) int.parse (parts[0]));
        yield store.remove_object (parts[2], null, ECal.ObjModType.ALL, ECal.OperationFlags.NONE, null);
    }
}
