/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// The settings Orby may look at and change, for Marble's settings tools. A setting this computer lacks is not listed.
class Orby.DesktopSettings : Object, Marble.SettingsProvider {
    private const string DARK_SCHEMA = "org.orbylis.settings-daemon.prefers-color-scheme";
    private const string NOTIFY_SCHEMA = "org.orbylis.notifications";
    private const string COLOR_SCHEMA = "org.gnome.settings-daemon.plugins.color";

    private const string BRIGHTNESS = "org.orbylis.gala.BrightnessManager";
    private const string BRIGHTNESS_PATH = "/org/orbylis/gala/BrightnessManager";
    private const string NM = "org.freedesktop.NetworkManager";
    private const string NM_PATH = "/org/freedesktop/NetworkManager";
    private const string BLUEZ = "org.bluez";

    private Marble.SettingEntry[] list = {};
    private string? adapter = null;

    public Marble.Authorizer? authorizer { get { return null; } }

    private static bool has_key (string schema, string key) {
        var source = SettingsSchemaSource.get_default ();
        var found = source == null ? null : source.lookup (schema, true);
        return found != null && found.has_key (key);
    }

    /** Looks for what this computer has. Call before the tools are used. */
    public async void probe () {
        Marble.SettingEntry[] found = {};
        if (has_key (DARK_SCHEMA, "color-scheme")) found += new Marble.SettingEntry ("dark-style", _("Dark style"), "bool", "Dark mode, dark theme.");
        if (has_key (NOTIFY_SCHEMA, "do-not-disturb")) found += new Marble.SettingEntry ("do-not-disturb", _("Do Not Disturb"), "bool", "Silence notifications.");
        if (has_key (COLOR_SCHEMA, "night-light-enabled")) found += new Marble.SettingEntry ("night-light", _("Night Light"), "bool", "Warmer screen colours in the evening.");
        try {
            var session = yield Bus.get (BusType.SESSION);
            var n = yield session.call (BRIGHTNESS, BRIGHTNESS_PATH, BRIGHTNESS, "GetNMonitors", null, new VariantType ("(i)"),
                                        DBusCallFlags.NONE, 2000);
            if (n.get_child_value (0).get_int32 () > 0) {
                var entry = new Marble.SettingEntry ("brightness", _("Screen brightness"), "number", "Percent.");
                entry.min = 1;
                entry.max = 100;
                found += entry;
            }
        } catch (Error e) {
            debug ("No brightness control: %s", e.message);
        }
        try {
            var system = yield Bus.get (BusType.SYSTEM);
            try {
                yield fetch (system, NM, NM_PATH, NM, "WirelessEnabled");
                found += new Marble.SettingEntry ("wifi", _("Wi-Fi"), "bool", "Wireless network.");
            } catch (Error e) {
                debug ("No Wi-Fi control: %s", e.message);
            }
            try {
                var objects = yield system.call (BLUEZ, "/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects", null,
                                                 new VariantType ("(a{oa{sa{sv}}})"), DBusCallFlags.NONE, 2000);
                var iter = objects.get_child_value (0).iterator ();
                Variant? object;
                while ((object = iter.next_value ()) != null) {
                    var interfaces = object.get_child_value (1);
                    if (interfaces.lookup_value ("org.bluez.Adapter1", null) != null) {
                        adapter = object.get_child_value (0).get_string ();
                        found += new Marble.SettingEntry ("bluetooth", _("Bluetooth"), "bool", "Wireless devices such as headphones.");
                        break;
                    }
                }
            } catch (Error e) {
                debug ("No Bluetooth: %s", e.message);
            }
        } catch (Error e) {
            debug ("No system bus: %s", e.message);
        }
        list = found;
    }

    public Marble.SettingEntry[] entries () {
        return list;
    }

    private static async Variant fetch (DBusConnection bus, string name, string path, string iface, string property) throws Error {
        var reply = yield bus.call (name, path, "org.freedesktop.DBus.Properties", "Get", new Variant ("(ss)", iface, property),
                                    new VariantType ("(v)"), DBusCallFlags.NONE, 5000);
        return reply.get_child_value (0).get_variant ();
    }

    private static async void store (DBusConnection bus, string name, string path, string iface, string property, Variant value) throws Error {
        yield bus.call (name, path, "org.freedesktop.DBus.Properties", "Set", new Variant ("(ssv)", iface, property, value), null,
                        DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, 30000);
    }

    private static string on_off (bool on) {
        return on ? "on" : "off";
    }

    public async string read_value (string id) throws Error {
        switch (id) {
            case "dark-style": return on_off (new Settings (DARK_SCHEMA).get_string ("color-scheme") == "prefer-dark");
            case "do-not-disturb": return on_off (new Settings (NOTIFY_SCHEMA).get_boolean ("do-not-disturb"));
            case "night-light": return on_off (new Settings (COLOR_SCHEMA).get_boolean ("night-light-enabled"));
            case "brightness":
                var session = yield Bus.get (BusType.SESSION);
                var reply = yield session.call (BRIGHTNESS, BRIGHTNESS_PATH, BRIGHTNESS, "GetGlobalBrightness", null,
                                                new VariantType ("(d)"), DBusCallFlags.NONE, 2000);
                return "%d".printf ((int) Math.round (reply.get_child_value (0).get_double () * 100));
            case "wifi":
                return on_off ((yield fetch (yield Bus.get (BusType.SYSTEM), NM, NM_PATH, NM, "WirelessEnabled")).get_boolean ());
            case "bluetooth":
                return on_off ((yield fetch (yield Bus.get (BusType.SYSTEM), BLUEZ, adapter, "org.bluez.Adapter1", "Powered")).get_boolean ());
            default:
                throw new Marble.ToolError.BAD_ARGUMENTS ("There is no setting called %s.".printf (id));
        }
    }

    public async void write_value (string id, string value) throws Error {
        var on = value == "on";
        switch (id) {
            case "dark-style": new Settings (DARK_SCHEMA).set_string ("color-scheme", on ? "prefer-dark" : "no-preference"); break;
            case "do-not-disturb": new Settings (NOTIFY_SCHEMA).set_boolean ("do-not-disturb", on); break;
            case "night-light": new Settings (COLOR_SCHEMA).set_boolean ("night-light-enabled", on); break;
            case "brightness":
                var session = yield Bus.get (BusType.SESSION);
                yield session.call (BRIGHTNESS, BRIGHTNESS_PATH, BRIGHTNESS, "SetGlobalBrightness",
                                    new Variant ("(d)", double.parse (value) / 100), null, DBusCallFlags.NONE, 2000);
                break;
            case "wifi":
                yield store (yield Bus.get (BusType.SYSTEM), NM, NM_PATH, NM, "WirelessEnabled", new Variant.boolean (on));
                break;
            case "bluetooth":
                yield store (yield Bus.get (BusType.SYSTEM), BLUEZ, adapter, "org.bluez.Adapter1", "Powered", new Variant.boolean (on));
                break;
            default:
                throw new Marble.ToolError.BAD_ARGUMENTS ("There is no setting called %s.".printf (id));
        }
        // The tool reads back what it wrote
        Settings.sync ();
    }
}
