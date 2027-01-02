#!/bin/bash
# pack-modules.sh <plain> <prior> <module>: fills each `const NAME = "@PACK@";` of <module> with the
# base64 of the zstd frame of <plain>/NAME, which holds base64 under a SPIRV_ name and the stage's
# text otherwise. A constant <prior> already holds under that name is copied as it is, so which
# zstd a host has never changes a file.
set -e
plain=$1 prior=$2 module=$3
map="$module.map"
: > "$map"
for name in $(sed -n 's/^const \([A-Za-z0-9_]*\) = "@PACK@";$/\1/p' "$module"); do
	held=
	[ -e "$prior" ] && held=$(sed -n "s/^const $name = \"\([^\"]*\)\";.*/\1/p" "$prior")
	if [ -z "$held" ]; then
		command -v zstd >/dev/null || { echo "pack-modules: no zstd on PATH to pack $name" >&2; exit 1; }
		case $name in
			SPIRV_*) base64 -d < "$plain/$name" > "$module.plain" ;;
			*) cp "$plain/$name" "$module.plain" ;;
		esac
		held=$(zstd -19 --no-check -q -c "$module.plain" | base64 | tr -d "\n")
		rm "$module.plain"
	fi
	echo "$name $held" >> "$map"
done
awk 'FNR == NR { packed[$1] = $2; next }
	/^const [A-Za-z0-9_]* = "@PACK@";$/ { $0 = "const " $2 " = \"" packed[$2] "\";" }
	{ print }' "$map" "$module" > "$module.new"
mv "$module.new" "$module"
rm "$map"
