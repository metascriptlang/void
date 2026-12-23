# serveDir <dir> <port file>: serves <dir> until the script ends, on the port it leaves in $PORT.
serveDir() {
	rm -f "$2"
	( exec python scripts/serveDir.py "$1" "$2" > /dev/null 2>&1 ) &
	server=$!
	trap 'kill "$server" 2>/dev/null || true' EXIT
	while [ ! -s "$2" ]; do
		kill -0 "$server" 2>/dev/null || { echo "FAIL scripts/serveDir.py could not serve $1"; exit 1; }
		sleep 0.1
	done
	PORT=$(cat "$2")
}
