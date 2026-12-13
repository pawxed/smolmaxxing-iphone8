#!/bin/sh
# Run llama-server as a launchd service on a jailbroken iPhone
# (Dopamine roothide), so it keeps serving while you use other apps.
#
# In NewTerm, as root:
#   su
#   sh service-roothide.sh install
#   sh service-roothide.sh remove
#
# Optional environment:
#   MODEL=/var/mobile/llama/models/Bonsai-1.7B-Q1_0.gguf
#   PORT=8080 THREADS=4 CTX=2048
#   JBROOT=/path/to/bootstrap    (normally already set by the roothide shell)
#
# Extra llama-server environment (expert pager, etc.) goes in
# /var/mobile/llama/server.env, one KEY=VALUE per line.
set -eu

LABEL=com.smolmaxxing.llama-server
DIR=/var/mobile/llama
MODEL=${MODEL:-$DIR/models/Bonsai-1.7B-Q1_0.gguf}
PORT=${PORT:-8080}
THREADS=${THREADS:-4}
CTX=${CTX:-2048}
JB=${JBROOT:-}
PLIST="${JB:+$JB/}Library/LaunchDaemons/$LABEL.plist"
ENVFILE=${ENVFILE:-$DIR/server.env}

xml_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

env_xml() {
	[ -f "$ENVFILE" ] || return 0
	echo "	<key>EnvironmentVariables</key>"
	echo "	<dict>"
	while IFS= read -r line; do
		case "$line" in ''|\#*) continue ;; esac
		key=${line%%=*}
		val=${line#*=}
		printf '		<key>%s</key><string>%s</string>\n' "$key" "$(printf '%s' "$val" | xml_escape)"
	done < "$ENVFILE"
	echo "	</dict>"
}

case "${1:-}" in
install)
	[ "$(id -u)" = 0 ] || { echo "run as root: su" >&2; exit 1; }
	[ -x "$DIR/llama-server" ] || { echo "missing $DIR/llama-server (run install-iphone8.sh first)" >&2; exit 1; }
	[ -f "$MODEL" ] || { echo "missing model $MODEL" >&2; exit 1; }
	[ -n "$JB" ] || echo "warning: JBROOT is not set, assuming /Library/LaunchDaemons is the bootstrap" >&2
	mkdir -p "$(dirname "$PLIST")" "$DIR"
	{
		cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$LABEL</string>
	<key>ProgramArguments</key>
	<array>
		<string>$DIR/llama-server</string>
		<string>-m</string><string>$MODEL</string>
		<string>--host</string><string>0.0.0.0</string>
		<string>--port</string><string>$PORT</string>
		<string>--jinja</string>
		<string>-t</string><string>$THREADS</string>
		<string>-c</string><string>$CTX</string>
		<string>-b</string><string>64</string>
		<string>-ub</string><string>64</string>
	</array>
	<key>WorkingDirectory</key>
	<string>$DIR</string>
	<key>UserName</key>
	<string>mobile</string>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<dict>
		<key>SuccessfulExit</key>
		<false/>
	</dict>
	<key>ThrottleInterval</key>
	<integer>10</integer>
	<key>StandardOutPath</key>
	<string>$DIR/server.log</string>
	<key>StandardErrorPath</key>
	<string>$DIR/server.log</string>
EOF
		env_xml
		echo "</dict>"
		echo "</plist>"
	} > "$PLIST"
	chown root:wheel "$PLIST"
	chmod 644 "$PLIST"
	touch "$DIR/server.log"
	chown mobile "$DIR/server.log" 2>/dev/null || true
	launchctl bootout system "$PLIST" 2>/dev/null || launchctl unload "$PLIST" 2>/dev/null || true
	launchctl bootstrap system "$PLIST" 2>/dev/null || launchctl load -w "$PLIST"
	echo "installed $LABEL on port $PORT"
	echo "check: launchctl print system/$LABEL | head -20"
	echo "log:   tail -f $DIR/server.log"
	;;
remove)
	[ "$(id -u)" = 0 ] || { echo "run as root: su" >&2; exit 1; }
	launchctl bootout system "$PLIST" 2>/dev/null || launchctl unload "$PLIST" 2>/dev/null || true
	rm -f "$PLIST"
	echo "removed $LABEL"
	;;
*)
	echo "usage: $0 install|remove" >&2
	exit 1
	;;
esac
