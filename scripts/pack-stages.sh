#!/bin/bash
# pack-stages.sh <printed> <prior> <out>: the stock stages src/void3d/stockRows.ms reads. A stage of
# an arm packed below is stored as base64 of its zstd frame, named <hash>.<bytes>.zst, when that
# is smaller than the stage as printed. The hash is of the stage as printed, and a stage <prior>
# already holds under that hash is copied as it is, so which zstd a host has never changes a file.
set -eo pipefail
printed=$1 prior=$2 out=$3
rm -rf "$out"
cp -R "$printed" "$out"
for arm in spirv glsl300es hlsl5; do
	[ -d "$out/$arm" ] || continue
	map="$out/$arm.map"
	: > "$map"
	for file in "$out/$arm"/*; do
		key=${file##*/}
		[ "$key" = rows ] && continue
		held=("$prior/$arm/$key".*.zst)
		if [ -e "${held[0]}" ]; then
			name=${held[0]##*/}
			cp "${held[0]}" "$out/$arm/$name"
		elif [ -e "$prior/$arm/$key" ]; then
			continue
		else
			command -v zstd >/dev/null || { echo "pack-stages: no zstd on PATH to pack $arm/$key" >&2; exit 1; }
			# SPIR-V and DXBC are printed as base64 and packed as the bytes they name.
			plain="$out/plain"
			case $arm in
				glsl300es) cp "$file" "$plain" ;;
				*) base64 -d < "$file" > "$plain" ;;
			esac
			size=$(wc -c < "$plain" | tr -d " ")
			name=$key.$size.zst
			zstd -19 --no-check -q -c "$plain" | base64 | tr -d "\n" > "$out/$arm/$name"
			base64 -d < "$out/$arm/$name" | zstd -dqc | cmp -s - "$plain" ||
				{ echo "pack-stages: $arm/$name does not unpack to its stage" >&2; exit 1; }
			if [ "$(wc -c < "$out/$arm/$name")" -ge "$(wc -c < "$file")" ]; then
				rm "$out/$arm/$name"
				continue
			fi
		fi
		rm "$file"
		echo "$key $name" >> "$map"
	done
	rm -f "$out/plain"
	awk 'FNR == NR { packed[$1] = $2; next }
		FNR == 2 { rows = $1 }
		FNR > 2 && FNR <= rows + 2 {
			split($0, column, "\t")
			line = column[1]
			for (i = 2; i in column; i++) line = line "\t" (column[i] in packed ? packed[column[i]] : column[i])
			$0 = line
		}
		{ print }' "$map" "$out/$arm/rows" > "$out/$arm/rows.new"
	mv "$out/$arm/rows.new" "$out/$arm/rows"
	rm "$map"
done
