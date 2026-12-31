#!/bin/bash
# usage: agent-test.sh AGENT_TEST_BINARY TESTDIR DATADIR   Needs orbylis-agent (or ORBY_AGENT) and, for a build of it that
# is not installed, ORBYLIS_AGENT_CATALOG.
bin=$1; here=$2; data=$3
export ORBY_AGENT=${ORBY_AGENT:-orbylis-agent}
command -v "$ORBY_AGENT" >/dev/null || { echo "no orbylis-agent: skipped"; exit 77; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p $work/bin $work/data $work/config $work/runtime $work/schemas $work/policy; chmod 700 $work/runtime
printf '#!/bin/sh\n[ "$1" = get-volume ] && echo "Volume: 0.40"\nexit 0\n' > $work/bin/wpctl
cp "$here/fake-claude.py" $work/bin/claude
chmod +x $work/bin/wpctl $work/bin/claude
cp "$data/org.orbylis.orby.gschema.xml" $work/schemas/
glib-compile-schemas $work/schemas || exit 1
export PATH=$work/bin:$PATH HOME=$work XDG_DATA_HOME=$work/data XDG_CONFIG_HOME=$work/config XDG_CACHE_HOME=$work/cache
export XDG_RUNTIME_DIR=$work/runtime GSETTINGS_BACKEND=keyfile GSETTINGS_SCHEMA_DIR=$work/schemas AGENT_WORK=$work
export ORBYLIS_AI_POLICY_DIR=$work/policy ORBYLIS_AGENT_AI_ENABLED=1 ORBYLIS_AGENT_CLAUDE_BINARY=$work/bin/claude
export DBUS_SESSION_BUS_ADDRESS=unix:path=$work/no-bus DBUS_SYSTEM_BUS_ADDRESS=unix:path=$work/no-bus
mkdir -p $work/config/glib-2.0/settings
printf "[org/orbylis/orby]\nbackend='agent'\n" > $work/config/glib-2.0/settings/keyfile
"$bin" $work
