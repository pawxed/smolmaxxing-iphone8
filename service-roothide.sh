#!/bin/sh
# Run llama-server as a launchd service on a jailbroken iPhone
# (Dopamine roothide), so it keeps serving while you use other apps.
#
# In NewTerm, as root:
#   su
#   sh service-roothide.sh install [model.gguf]
#   sh service-roothide.sh status
#   sh service-roothide.sh remove
#
# Environment: MODEL, PORT (8080), THREADS (4), CTX (2048), BATCH (64),
#   UBATCH (64), JBROOT (auto-detected), ENVFILE (/var/mobile/llama/server.env)
set -eu

LABEL=com.smolmaxxing.llama-server
DIR=/var/mobile/llama
PORT=${PORT:-8080}
THREADS=${THREADS:-4}
CTX=${CTX:-2048}
BATCH=${BATCH:-64}
UBATCH=${UBATCH:-64}
ENVFILE=${ENVFILE:-$DIR/server.env}

# The roothide bootstrap root: $JBROOT if the shell sets it, else derived from
# where the bootstrap tools live, else /var/jb.
find_jb() {
	if [ -n "${JBROOT:-}" ]; then printf '%s\n' "$JBROOT"; return; fi
	for t in launchctl ldid dpkg Sileo; do
		p=$(command -v "$t" 2>/dev/null) || continue
		case "$p" in
			*/usr/bin/*|*/usr/sbin/*|*/usr/libexec/*) printf '%s\n' "${p%/usr/*}"; return ;;
		esac
	done
	if [ -d /var/jb ]; then printf '%s\n' /var/jb; return; fi
	printf '\n'
}

JB=$(find_jb)
PLIST="${JB:-}/Library/LaunchDaemons/$LABEL.plist"

pick_model() {
	if [ -n "${1:-}" ]; then printf '%s\n' "$1"; return; fi
	if [ -n "${MODEL:-}" ]; then printf '%s\n' "$MODEL"; return; fi
	for f in "$DIR/models"/*.gguf "$DIR"/*.gguf; do
		if [ -f "$f" ]; then printf '%s\n' "$f"; return; fi
	done
	printf '\n'
}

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

require_root() {
	[ "$(id -u)" = 0 ] || { echo "run as root: su" >&2; exit 1; }
}

bootout() {
	launchctl bootout "system/$LABEL" 2>/dev/null || \
	launchctl bootout system "$PLIST" 2>/dev/null || \
	launchctl unload "$PLIST" 2>/dev/null || true
}

install_svc() {
	require_root
	[ -n "$JB" ] || { echo "cannot find the bootstrap root; run: JBROOT=<path> sh $0 install" >&2; exit 1; }
	[ -x "$DIR/llama-server" ] || { echo "missing $DIR/llama-server (run install-iphone8.sh first)" >&2; exit 1; }
	MODEL=$(pick_model "${1:-}")
	[ -n "$MODEL" ] && [ -f "$MODEL" ] || { echo "no .gguf found; pass one: sh $0 install /var/mobile/llama/models/x.gguf" >&2; exit 1; }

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
		<string>-b</string><string>$BATCH</string>
		<string>-ub</string><string>$UBATCH</string>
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
	chown root:wheel "$PLIST" 2>/dev/null || chown root "$PLIST"
	chmod 644 "$PLIST"
	touch "$DIR/server.log"
	chown mobile "$DIR/server.log" 2>/dev/null || true

	bootout
	launchctl bootstrap system "$PLIST" 2>/dev/null || launchctl load -w "$PLIST" 2>/dev/null || {
		echo "launchctl could not load $PLIST" >&2; exit 1; }
	sleep 2
	echo "installed $LABEL: port $PORT, model $MODEL"
	echo "--- server.log ---"
	tail -n 8 "$DIR/server.log" 2>/dev/null || true
	echo "--- process ---"
	ps aux 2>/dev/null | grep '[l]lama-server' || echo "llama-server is not running (check the log above)"
}

status_svc() {
	echo "plist: ${PLIST}"
	echo "--- launchctl ---"
	launchctl print "system/$LABEL" 2>/dev/null | head -15 || echo "not loaded"
	echo "--- process ---"
	ps aux 2>/dev/null | grep '[l]lama-server' || echo "no llama-server process"
	echo "--- server.log ---"
	tail -n 15 "$DIR/server.log" 2>/dev/null || echo "no log"
}

remove_svc() {
	require_root
	bootout
	rm -f "$PLIST"
	echo "removed $LABEL"
}

case "${1:-}" in
	install) shift; install_svc "$@" ;;
	status)  status_svc ;;
	remove)  remove_svc ;;
	*) echo "usage: $0 install [model.gguf] | status | remove" >&2; exit 1 ;;
esac
