#!/bin/sh
# Run this ON THE iPHONE (NewTerm / SSH), from the extracted folder.
# Installs the binaries into /var/mobile/llama and signs them for Dopamine.
set -eu

DIR="${LLAMA_DIR:-/var/mobile/llama}"
HERE="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$DIR/models"
for b in smolchat llama-simple llama-server llama-bench tinyppl; do
	cp "$HERE/$b" "$DIR/$b"
	chmod 755 "$DIR/$b"
done
cp "$HERE/ent.xml" "$DIR/ent.xml"

if command -v ldid >/dev/null 2>&1; then
	for b in smolchat llama-simple llama-server llama-bench tinyppl; do
		ldid -S"$DIR/ent.xml" "$DIR/$b"
	done
	echo "signed with $DIR/ent.xml"
else
	echo "WARNING: ldid not found. Install 'ldid' from Sileo or the binaries will be killed at launch."
fi

cat > "$DIR/run.sh" <<'EOF'
#!/bin/sh
cd /var/mobile/llama
exec ./smolchat -m models/Bonsai-1.7B-Q1_0.gguf --no-think -t 4 "$@"
EOF
chmod 755 "$DIR/run.sh"

echo "installed to $DIR"
echo "next: put a GGUF into $DIR/models and run $DIR/run.sh"
