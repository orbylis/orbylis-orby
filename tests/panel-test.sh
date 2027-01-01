#!/bin/bash
# usage: panel-test.sh PANEL_TEST_BINARY TESTDIR DATADIR   On a private bus and a headless display (skips without them).
set -e
bin=$1; here=$2; data=$3
command -v gtk4-broadwayd >/dev/null || { echo "no headless display: skipped"; exit 77; }
command -v ${DBUS_DAEMON:-dbus-daemon} >/dev/null || { echo "no dbus-daemon: skipped"; exit 77; }
work=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; rm -rf $work' EXIT
mkdir -p $work/data/applications $work/runtime $work/schemas; chmod 700 $work/runtime
printf '[Desktop Entry]\nType=Application\nName=Writer\nExec=true\n' > $work/data/applications/org.example.Writer.desktop
printf '[Desktop Entry]\nType=Application\nName=Calendar\nExec=true\nImplements=org.orbylis.AssistantTools1;\n' \
    > $work/data/applications/org.example.calendar.desktop
# Without this cache GLib 2.91 does not list what the app implements
update-desktop-database "$work/data/applications"
cp "$data/org.orbylis.orby.gschema.xml" $work/schemas/
glib-compile-schemas $work/schemas
export XDG_CACHE_HOME=$work/cache XDG_DATA_HOME=$work/data XDG_CONFIG_HOME=$work/config XDG_RUNTIME_DIR=$work/runtime
export GSETTINGS_BACKEND=memory GSETTINGS_SCHEMA_DIR=$work/schemas FAKE_LOG=$work/chat.log

FAKE_ONLY_TOOLS=1 FAKE_REMOTE=1 FAKE_TOOLS="$here/panel-script.json" python3 -I "$here/fake-service.py" $work/api.sock &
for i in $(seq 50); do [ -S $work/api.sock ] && break; sleep 0.1; done

cat > $work/bus.conf <<BUS
<busconfig><type>session</type><listen>unix:dir=$work</listen><auth>EXTERNAL</auth>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy></busconfig>
BUS
${DBUS_DAEMON:-dbus-daemon} --config-file=$work/bus.conf --nofork --print-address=3 3>$work/address &
for i in $(seq 50); do [ -s $work/address ] && break; sleep 0.1; done
export DBUS_SESSION_BUS_ADDRESS=$(head -1 $work/address) DBUS_SYSTEM_BUS_ADDRESS=unix:path=$work/no-system-bus
export ORBYLIS_MODELS_SOCKET=$work/api.sock

display=:$((20 + RANDOM % 70))
gtk4-broadwayd $display >$work/display.log 2>&1 &
sleep 1
GDK_BACKEND=broadway BROADWAY_DISPLAY=$display GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1 "$bin" writer &
for i in $(seq 50); do
    gdbus call --session -d org.freedesktop.DBus -o /org/freedesktop/DBus -m org.freedesktop.DBus.NameHasOwner org.example.Writer 2>/dev/null | grep -q true && break
    sleep 0.2
done
sleep 1
"$bin"
