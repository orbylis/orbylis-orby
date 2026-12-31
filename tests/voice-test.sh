#!/bin/bash
# usage: voice-test.sh VOICE_TEST_BINARY LISTEN_BINARY TESTDIR DATADIR   On a private bus and a headless display, with
# files for the microphone and speakers. With ORBY_VOICE_DIR holding the speech models, speaking and "Hey Orby" too.
set -e
bin=$1; listen=$2; here=$3; data=$4
command -v gtk4-broadwayd >/dev/null || { echo "no headless display: skipped"; exit 77; }
command -v ${DBUS_DAEMON:-dbus-daemon} >/dev/null || { echo "no dbus-daemon: skipped"; exit 77; }
work=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; rm -rf $work' EXIT
mkdir -p $work/bin $work/data $work/runtime $work/schemas; chmod 700 $work/runtime
cat > $work/bin/wpctl <<'WP'
#!/bin/sh
echo "$@" >> "$FAKE_WPCTL_LOG"
[ "$1" = get-volume ] && echo "Volume: 0.40"
exit 0
WP
chmod +x $work/bin/wpctl
cp "$data/org.orbylis.orby.gschema.xml" $work/schemas/
glib-compile-schemas $work/schemas
export PATH=$work/bin:$PATH FAKE_WPCTL_LOG=$work/wpctl.log
export XDG_DATA_HOME=$work/data XDG_CONFIG_HOME=$work/config XDG_RUNTIME_DIR=$work/runtime
export GSETTINGS_BACKEND=keyfile GSETTINGS_SCHEMA_DIR=$work/schemas ORBY_LISTEN=$listen
if [ -n "$ORBY_VOICE_DIR" ]; then export HAVE_VOICE_MODELS=1; fi

FAKE_ONLY_TOOLS=1 FAKE_TOOLS="$here/voice-script.json" python3 -I "$here/fake-service.py" $work/api.sock &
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
GDK_BACKEND=broadway BROADWAY_DISPLAY=$display GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1 "$bin" $work
