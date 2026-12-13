#!/bin/sh
# Run in NewTerm on the iPhone. Finds out why Safari can reach the Ollama
# server but curl / other apps cannot, and optionally rebinds it to IPv4.
#
#   sh ollama-fix.sh              # diagnose only
#   sh ollama-fix.sh --fix        # restart `ollama serve` on 0.0.0.0
#
# PORT defaults to 11434; pass PORT=8080 if your server is on 8080.
set -u

PORT=${PORT:-11434}
FIX=0
[ "${1:-}" = "--fix" ] && FIX=1

say() { printf '%s\n' "$*"; }

say "== ollama processes =="
ps aux 2>/dev/null | grep '[o]llama' || say "no ollama process found"

say ""
say "== listeners on :$PORT =="
if command -v lsof >/dev/null 2>&1; then
	lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || say "nothing is listening on :$PORT"
elif command -v netstat >/dev/null 2>&1; then
	netstat -ltn 2>/dev/null | grep -E "\.$PORT( |$)" || say "nothing is listening on :$PORT"
else
	say "no lsof/netstat in PATH"
fi

say ""
say "== probes (same port, different addresses) =="
probe() { # label url
	if command -v curl >/dev/null 2>&1; then
		code=$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$2" 2>/dev/null) && \
			say "$1  $2 -> HTTP $code" || say "$1  $2 -> connection failed"
	elif command -v wget >/dev/null 2>&1; then
		if wget -q -T 5 -O /dev/null "$2" 2>/dev/null; then
			say "$1  $2 -> ok"
		else
			say "$1  $2 -> connection failed"
		fi
	else
		say "no curl or wget in PATH"
	fi
}
probe "IPv4     " "http://127.0.0.1:$PORT/"
probe "IPv6     " "http://[::1]:$PORT/"
probe "localhost" "http://localhost:$PORT/"

say ""
say "== reading =="
say "If IPv6 works but IPv4 does not, the server is bound to ::1 only:"
say "Safari tries both addresses, curl 127.0.0.1 and most apps do not."
say "If IPv4 and IPv6 both work but an app still fails, the app is not"
say "using this address/port (check its base URL, use 127.0.0.1, not localhost)."
say "If nothing works but Safari shows a page, Safari is showing a cached copy."

if [ "$FIX" = 1 ]; then
	say ""
	say "== restarting ollama on 0.0.0.0:$PORT =="
	command -v ollama >/dev/null 2>&1 || { say "no ollama binary in PATH"; exit 1; }
	pkill -x ollama 2>/dev/null || pkill ollama 2>/dev/null || true
	sleep 1
	OLLAMA_HOST="0.0.0.0:$PORT" OLLAMA_ORIGINS='*' nohup ollama serve >/var/mobile/ollama.log 2>&1 &
	sleep 3
	tail -n 8 /var/mobile/ollama.log 2>/dev/null
	say ""
	say "now retry: curl -s http://127.0.0.1:$PORT/api/tags | head"
fi
