/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * The weather, from the desktop's weather service (org.orbylis.Weather1, orbylis-weather), which the panel shows too,
 * so that the two agree. "Here" is what it is for the panel: the town chosen in Date & Time settings, otherwise where
 * the computer is. The service only takes places it knows, so nothing else can ride along in the question.
 */
class Orby.WeatherPack : Marble.ToolPack {
    public override string id { get { return "weather"; } }

    /** What the service says about a place, or about here when it is empty */
    private static async Json.Object look_up (string place, Cancellable? cancel) throws Error {
        var bus = yield Bus.get (BusType.SESSION, cancel);
        try {
            var reply = yield bus.call ("org.orbylis.Weather1", "/org/orbylis/Weather1", "org.orbylis.Weather1", "Lookup",
                                        new Variant ("(s)", place), new VariantType ("(s)"), DBusCallFlags.NONE, 60000, cancel);
            unowned string json;
            reply.get ("(&s)", out json);
            return Json.from_string (json).get_object ();
        } catch (IOError.CANCELLED e) {
            throw e;
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            var ask = place == "" ? " Ask the person which place they mean." : " Try a city nearby, or City, Country.";
            throw new Marble.ToolError.FAILED (e.message + "." + ask);
        }
    }

    private static string place_of (Json.Object answer) {
        return answer.get_object_member ("report").get_string_member ("place");
    }

    // The service gives °C and km/h, and the units the panel shows them in
    private static string temperature (Json.Object answer, Json.Object from, string name) {
        if (!from.has_member (name)) return "unknown";
        var celsius = from.get_double_member (name);
        var f = answer.get_boolean_member ("fahrenheit");
        return "%d %s".printf ((int) Math.round (f ? celsius * 9 / 5 + 32 : celsius), f ? "°F" : "°C");
    }

    private static string wind (Json.Object answer, Json.Object now) {
        if (!now.has_member ("wind")) return "";
        var kmh = now.get_double_member ("wind");
        var direction = now.get_string_member_with_default ("wind_direction", "");
        var speed = answer.get_string_member ("speed");
        string value;
        switch (speed) {
            case "mph": value = "%d mph".printf ((int) Math.round (kmh / 1.609344)); break;
            case "ms": value = "%d m/s".printf ((int) Math.round (kmh / 3.6)); break;
            case "knots": value = "%d knots".printf ((int) Math.round (kmh / 1.852)); break;
            default: value = "%d km/h".printf ((int) Math.round (kmh)); break;
        }
        return ", wind %s %s".printf (value, direction).strip ();
    }

    public static string describe_forecast (Json.Object answer) {
        var report = answer.get_object_member ("report");
        var now = report.get_object_member ("current");
        var text = new StringBuilder ();
        text.append_printf ("Weather for %s, from %s.\nNow: %s, %s", place_of (answer),
                            report.get_string_member ("attribution"), now.get_string_member ("summary"),
                            temperature (answer, now, "temperature"));
        if (now.has_member ("feels_like")) text.append (", feels like " + temperature (answer, now, "feels_like"));
        text.append (wind (answer, now));
        if (now.has_member ("humidity")) text.append_printf (", humidity %d%%", (int) now.get_double_member ("humidity"));
        text.append (".");

        var days = 0;
        foreach (var node in report.get_array_member ("days").get_elements ()) {
            var day = node.get_object ();
            var date = new DateTime.from_iso8601 (day.get_string_member ("date"), null);
            text.append_printf ("\n%s: %s, %s to %s", date.format ("%A %-d %B"), day.get_string_member ("summary"),
                                temperature (answer, day, "low"), temperature (answer, day, "high"));
            if (++days == 5) break;
        }
        return text.str;
    }

    public static string describe_alerts (Json.Object answer) {
        // Warnings are the National Weather Service's, for the United States and its territories
        if (!answer.get_boolean_member ("nws")) return "Severe weather warnings are only available for the United States.";
        string[] lines = {};
        foreach (var node in answer.get_array_member ("alerts").get_elements ()) {
            var alert = node.get_object ();
            var headline = alert.get_string_member ("headline");
            var event = alert.get_string_member ("event");
            lines += headline == "" ? event : "%s: %s".printf (event, headline);
            if (lines.length == 8) break;
        }
        var place = place_of (answer);
        return lines.length == 0 ? "No severe weather warnings are in force for %s.".printf (place)
                                 : "Warnings for %s:\n%s".printf (place, string.joinv ("\n", lines));
    }

    private class Forecast : Marble.Tool {
        public Forecast () {
            Object (name: "weather.forecast",
                    description: "The weather now and for the next days. Leave place empty for where the person is.",
                    schema: "{\"type\":\"object\",\"properties\":{\"place\":{\"type\":\"string\",\"description\":\"A city, such as Paris or Paris, France\"}}}",
                    tier: Marble.ToolTier.READ, permissions: new string[] { "weather.read" });
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var answer = yield look_up (args.get_string_member_with_default ("place", "").strip (), ctx.cancel);
            var result = new Marble.ToolResult (describe_forecast (answer));
            result.summary = _("Got the weather for %s").printf (place_of (answer));
            return result;
        }

        public override string describe (Json.Object args) {
            var place = args.get_string_member_with_default ("place", "");
            return place == "" ? _("Get the weather here") : _("Get the weather for %s").printf (place);
        }
    }

    private class Alerts : Marble.Tool {
        public Alerts () {
            Object (name: "weather.alerts",
                    description: "Severe weather warnings in force (United States only). Leave place empty for where the person is.",
                    schema: "{\"type\":\"object\",\"properties\":{\"place\":{\"type\":\"string\"}}}",
                    tier: Marble.ToolTier.READ, permissions: new string[] { "weather.read" },
                    taint_source: "the weather service", public_source: true);
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var answer = yield look_up (args.get_string_member_with_default ("place", "").strip (), ctx.cancel);
            return new Marble.ToolResult (describe_alerts (answer));
        }

        public override string describe (Json.Object args) {
            return _("Look for weather warnings");
        }
    }

    public override void register_tools (Marble.ToolRegistry registry) throws Marble.ToolError {
        registry.add (new Forecast ());
        registry.add (new Alerts ());
    }
}
