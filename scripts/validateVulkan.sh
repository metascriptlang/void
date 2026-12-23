#!/bin/bash
# Run the Vulkan device check under the Khronos validation layer, its core and its synchronization checks on.
# vulkanLayerCheck goes first: it plants one fault of each kind and is red unless the layer reports both, so an
# absent layer or a switched-off check cannot read as green. VK_LAYER_PATH names the folder of the layer's
# manifest where the layer is not installed.
# Usage: scripts/validateVulkan.sh
set -u
cd "$(dirname "$0")/.." || exit 2
MSC="${MSC:-msc}"
mkdir -p out
export VOID_VULKAN_VALIDATION=1 VK_LAYER_SETTINGS_PATH="$PWD/out/vk_layer_settings.txt"
printf 'khronos_validation.%s\n' "validate_sync = true" "syncval_shader_accesses_heuristic = true" \
	"enable_message_limit = false" > "$VK_LAYER_SETTINGS_PATH"
for check in vulkanLayerCheck webgpuVulkanCheck; do
	log="out/validate-$check.log"
	if ! "$MSC" test -d:voidVulkan "src/test/$check.ms" > "$log" 2>&1; then
		echo "validateVulkan: $check is red, $(grep -c 'vulkan error' "$log") errors from the layer, see $log"
		grep -aE 'vulkan error|AssertionError|not installed' "$log" | sort -u | head -5 | cut -c1-300
		exit 1
	fi
done
echo "validateVulkan: the layer reports both planted faults and none from webgpuVulkanCheck"
