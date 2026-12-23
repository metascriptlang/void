#!/bin/bash
# Validate every .spv file in a directory with spirv-val under Vulkan 1.1's rules, the ones Dawn asks for
# (SpirvValidation.cpp:38 @da6952f30); exit non-zero naming the first that fails.
# naga's SPIR-V reader is not used: it reads OpImageQuerySize(Lod) of an arrayed image as the size alone
# (naga 25.0.1 front/spv/image.rs parse_image_query_size, "TODO: handle arrays and cubes"), so it refuses
# the layer count every texel load of an array texture reads.
# Usage: scripts/validateSpirv.sh [dir]   (default out/irPrograms, which scripts/regen-shaders.sh --check fills)
set -u
dir="${1:-out/irPrograms}"
command -v spirv-val > /dev/null || { echo "validateSpirv: spirv-val is not on PATH (spirv-tools)"; exit 2; }
count=0
for file in "$dir"/*.spv; do
	[ -e "$file" ] || { echo "validateSpirv: no .spv file in $dir"; exit 2; }
	if ! spirv-val --target-env vulkan1.1 "$file" > /dev/null 2> "$dir/spirv-val.log"; then
		echo "validateSpirv: spirv-val refused $file"
		cat "$dir/spirv-val.log"
		exit 1
	fi
	count=$((count + 1))
done
rm -f "$dir/spirv-val.log"
echo "validateSpirv: spirv-val accepted $count files in $dir"
