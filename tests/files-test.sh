#!/bin/bash
# usage: files-test.sh TEST_BINARY NOTIFIER_BINARY DATADIR
bin=$1; notifier=$2; data=$3
work=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$work"' EXIT
mkdir -p $work/bin $work/data $work/config $work/runtime $work/state $work/schemas $work/policy; chmod 700 $work/runtime
cp "$data/org.orbylis.orby.gschema.xml" $work/schemas/
glib-compile-schemas $work/schemas || exit 1
# Stands for systemd: it notes what it was asked, and fails when told to
printf '#!/bin/sh\necho "$*" >> %s/systemctl.log\n[ ! -e %s/no-systemd ]\n' $work $work > $work/bin/systemctl
chmod +x $work/bin/systemctl
export PATH=$work/bin:$PATH HOME=$work/home XDG_DATA_HOME=$work/data XDG_CONFIG_HOME=$work/config XDG_CACHE_HOME=$work/cache
export XDG_STATE_HOME=$work/state XDG_RUNTIME_DIR=$work/runtime GSETTINGS_BACKEND=keyfile GSETTINGS_SCHEMA_DIR=$work/schemas
export ORBYLIS_AI_POLICY_DIR=$work/policy

mine=$work/home/Documents\ and\ such; other=$work/home/private
mkdir -p "$mine/old things" "$other"
echo "the boiler was serviced in May" > "$mine/boiler.txt"
printf '%%PDF-1.4\n\000\001' > "$mine/lease.pdf"
echo "secret boiler words" > "$other/boiler secrets.txt"
ln -s "$other/boiler secrets.txt" "$mine/boiler link.txt"
echo "boiler" > "$mine/.boiler.swp"
printf '#!/bin/sh\n' > "$mine/boiler.sh"; chmod +x "$mine/boiler.sh"
mkdir -p $work/config/glib-2.0/settings
printf "[org/orbylis/orby]\nfolders=@mas ['%s']\n" "$mine" > $work/config/glib-2.0/settings/keyfile

address=$(${DBUS_DAEMON:-dbus-daemon} --session --fork --print-address --print-pid=3 3>$work/bus.pid) || exit 1
export DBUS_SESSION_BUS_ADDRESS=$address DBUS_SYSTEM_BUS_ADDRESS=unix:path=$work/no-bus
trap 'kill $(cat $work/bus.pid) $(jobs -p) 2>/dev/null; rm -rf "$work"' EXIT
"$bin" --services $work "$mine" "$other" &
for i in $(seq 50); do [ -e $work/ready ] && break; sleep 0.1; done
"$bin" $work "$mine" "$other" "$notifier"
