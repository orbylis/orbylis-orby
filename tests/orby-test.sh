#!/bin/bash
# usage: orby-test.sh ORBY_TEST_BINARY TESTDIR
set -e
bin=$1; here=$2
work=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; rm -rf $work' EXIT
mkdir -p $work/bin $work/data/applications $work/policy $work/runtime; chmod 700 $work/runtime

# wpctl: remembers the volume, and writes down what it was told
cat > $work/bin/wpctl <<'WP'
#!/bin/sh
echo "$@" >> "$FAKE_WPCTL_LOG"
[ "$1" = get-volume ] && echo "Volume: $(cat "$FAKE_WPCTL_LOG.level" 2>/dev/null || echo 0.40)"
[ "$1" = set-volume ] && echo "${3%\%}" | awk '{printf "%.2f\n", $1/100}' > "$FAKE_WPCTL_LOG.level"
exit 0
WP
chmod +x $work/bin/wpctl
printf '[Desktop Entry]\nType=Application\nName=Test Notes\nExec=true\n' > $work/data/applications/test-notes.desktop
printf '[Desktop Entry]\nType=Application\nName=Mail\nExec=true\n' > $work/data/applications/org.orbylis.mail.desktop

# An app that offers tools; the test itself answers for it
printf '[Desktop Entry]\nType=Application\nName=Calendar\nExec=true\nImplements=org.orbylis.AssistantTools1;\n' \
    > $work/data/applications/org.example.calendar.desktop
# Without this cache GLib 2.91 does not list what the app implements
update-desktop-database "$work/data/applications"
mkdir -p $work/home
export HOME=$work/home XDG_CACHE_HOME=$work/cache

export PATH=$work/bin:$PATH FAKE_WPCTL_LOG=$work/wpctl.log FAKE_POLICY_DIR=$work/policy ORBYLIS_AI_POLICY_DIR=$work/nothing
export XDG_DATA_HOME=$work/data XDG_CONFIG_HOME=$work/config XDG_RUNTIME_DIR=$work/runtime GSETTINGS_BACKEND=memory

FAKE_ONLY_TOOLS=1 FAKE_TOOLS="$here/tool-script.json" python3 -I "$here/fake-service.py" $work/api.sock &
for i in $(seq 50); do [ -S $work/api.sock ] && break; sleep 0.1; done

# A bus of its own, so that nothing here reaches the desktop's players, pairing or screen
cat > $work/bus.conf <<BUS
<busconfig><type>session</type><listen>unix:dir=$work</listen><auth>EXTERNAL</auth>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy></busconfig>
BUS
${DBUS_DAEMON:-dbus-daemon} --config-file=$work/bus.conf --nofork --print-address=3 3>$work/address &
for i in $(seq 50); do [ -s $work/address ] && break; sleep 0.1; done
export DBUS_SESSION_BUS_ADDRESS=$(head -1 $work/address) DBUS_SYSTEM_BUS_ADDRESS=unix:path=$work/no-system-bus
ORBYLIS_MODELS_SOCKET=$work/api.sock "$bin"
