#!/bin/sh
# The readback checks in a browser: tests/integration/webPrograms.ms holds them all in one build a
# backend, and scripts/web3d.mjs runs each on a page of its own in headless Chrome, judged by its own
# thresholds as on GL core, not by D3D11 bytes. The campfire example built for WebGPU must present
# frames that are not one colour (scripts/webPresent.mjs).
#
#   sh scripts/web3d.sh            build, then run every check in both presets
#   sh scripts/web3d.sh --run      run what out/web3d already holds
set -e
cd "$(dirname "$0")/.."
. scripts/serveDir.sh
OUT=out/web3d
mkdir -p out
CHROME="${CHROME:-$(node scripts/chromePath.mjs)}"

# name, or name:setting,setting for a check that also runs under each of those settings.
WEB_CHECKS="alphaKill:VOID_ALPHA_KILL_PIXEL_ART=1,VOID_ALPHA_KILL_SOLID=1 bigGlyph billboardBlend:VOID_BILLBOARD_BLEND_PIXEL_ART=1
	cardTable cubeReflection:VOID_CUBE_PIXEL_ART=1 dirShadow:VOID_DIR_SHADOW_PIXEL_ART=1,\
VOID_DIR_SHADOW_CASE=14,VOID_DIR_SHADOW_CASE=14&VOID_DIR_SHADOW_PIXEL_ART=1,\
VOID_DIR_SHADOW_CASE=15,VOID_DIR_SHADOW_CASE=15&VOID_DIR_SHADOW_PIXEL_ART=1,\
VOID_DIR_SHADOW_CASE=14&VOID_DIR_SHADOW_PERSPECTIVE=1,\
VOID_DIR_SHADOW_CASE=15&VOID_DIR_SHADOW_PERSPECTIVE=1,\
VOID_DIR_SHADOW_CASE=16,VOID_DIR_SHADOW_CASE=16&VOID_DIR_SHADOW_PIXEL_ART=1,\
VOID_DIR_SHADOW_CASE=17,VOID_DIR_SHADOW_CASE=16&VOID_DIR_SHADOW_PCF5=1,\
VOID_DIR_SHADOW_CASE=18,VOID_DIR_SHADOW_CASE=19,VOID_DIR_SHADOW_CASE=20,VOID_DIR_SHADOW_CASE=21
	mapMaterial:VOID_MAP_PIXEL_ART=1
	materialLodBias:VOID_LOD_BIAS=2,VOID_LOD_BIAS=2&VOID_LOD_LIT=1 materialStencil
	movingMaterial:VOID_MOVING_PIXEL_ART=1 mrtBlend renderOrder:VOID_RENDER_ORDER_PIXEL_ART=1
	sortLayer:VOID_SORT_LAYER_PIXEL_ART=1 targetTexture:VOID_TARGET_TEXTURE_PRESET=pixelArt
	worldLabel:VOID_WORLD_LABEL_PRESET=pixelArt exposure:VOID_EXPOSURE_PIXEL_ART=1
	copyAlpha decal:VOID_DECAL_STENCIL=1 sao:VOID_SAO_OFF=1 fog:VOID_FOG_OFF=1 screenColour screenDepth screenRect graphicsLine:VOID_REVERSE_DEPTH=1 browserEmoji browserFace pbrEffects textureBudget reverseDepth occlusion ssr:VOID_REVERSE_DEPTH=1
	forwardOutline:VOID_OUTLINE_FRAMEBUFFER_FACTOR=2,VOID_OUTLINE_STENCIL=1,VOID_REVERSE_DEPTH=1
	particleVisual:VOID_PARTICLE_VISUAL_PIXEL_ART=1 particleMesh:VOID_PARTICLE_MESH_PIXEL_ART=1
	lightShadows:VOID_LIGHT_SHADOW_CASE=1,VOID_LIGHT_SHADOW_CASE=2,VOID_LIGHT_SHADOW_CASE=3,\
VOID_LIGHT_SHADOW_CASE=1&VOID_LIGHT_SHADOW_PCF=1,VOID_LIGHT_SHADOW_SECOND=1,\
VOID_LIGHT_SHADOW_CASE=1&VOID_LIGHT_SHADOW_SECOND=1
	meshLod:VOID_MESH_LOD_INDEX32=1,VOID_MESH_LOD_OUTLINE=1,\
VOID_MESH_LOD_INDEX32=1&VOID_MESH_LOD_OUTLINE=1
	specularTexture forwardSpecular meshInstances skinJoints doorBlendModes pipelineCacheOwner sceneTarget storeIdentity pictureMask nodeDepth externalImageCopy imageLoad gltfLoad mipFrame anisotropy fxaaForward:VOID_FXAA_CASE=1,VOID_FXAA_CASE=2 appEffects:VOID_EFFECTS_HDR=1 blockFrame blockImage gltfBlocks gltfOffFrame pictureOffFrame pageMemory:VOID_SCREEN_DEPTH=1 physicalMaterials particleGpuTarget particleCapture mouseLockRefused thrownInApp:VOID_THROW_IN=init,VOID_THROW_IN=frame,VOID_THROW_IN=event,VOID_THROW_IN=timer"
WGPU_CHECKS="externalImageCopy imageLoad gltfLoad mipFrame blockFrame blockImage gltfBlocks gltfOffFrame skinJoints physicalMaterials particleGpuTarget askedPipelines pageMemory:VOID_SCREEN_DEPTH=1 screenDepth pbrEffects textureBudget reverseDepth occlusion nodeDepth
	ssr:VOID_REVERSE_DEPTH=1 graphicsLine:VOID_REVERSE_DEPTH=1 movingMaterial:VOID_MOVING_PIXEL_ART=1
	dirShadow:VOID_DIR_SHADOW_CASE=6,VOID_DIR_SHADOW_PCF5=1,\
VOID_DIR_SHADOW_CASE=18,VOID_DIR_SHADOW_CASE=19,VOID_DIR_SHADOW_CASE=20,VOID_DIR_SHADOW_CASE=21"
# The files the checks fetch from beside their page.
WEB_FILES="png/alpha2x2.png hdr/runs.hdr exr/dwaa.exr
	gltf/texturedScene.glb gltf/texturedSplit.gltf gltf/texturedSplit.bin gltf/texturedSplit.png gltf/blockWall.gltf
	gltf/blockWall.glb gltf/meshopt/morphXor.glb gltf/draco/sequentialRaw.gltf gltf/draco/sequentialRaw.drc
	gltf/physicalPanels.gltf
	ktx2/gradientBc1.ktx2 ktx2/gradientBc1Zlib.ktx2 ktx2/gradientEtc2.ktx2 ktx2/cut.ktx2 ktx2/basis/uastcModes.ktx2
	ktx2/basis/uastcZstd.ktx2 ktx2/basis/etc1sAlpha.ktx2 ktx2/basis/etc1sOdd.ktx2 ktx2/basis/bc7Zstd.ktx2"
# The checkout physicalThree.html draws with, at the commit physicalMaterials.ms's table is for.
THREE="${VOID_THREE:-$HOME/projects/three.js}"
THREE_COMMIT=61de141
THREE_FILES="build/three.module.js build/three.core.js examples/jsm/loaders/GLTFLoader.js
	examples/jsm/utils/BufferGeometryUtils.js examples/jsm/utils/SkeletonUtils.js"

[ -x "$CHROME" ] || { echo "SKIP web3d: no Chrome at $CHROME"; exit 0; }
command -v python >/dev/null || { echo "SKIP web3d: no python to serve $OUT"; exit 0; }
node --test scripts/web3d.test.mjs

webBuild() {
	VOID_WEB_ENTRY="$1" VOID_WEB_BACKENDS="$2" VOID_WEB_DEST="$3" VOID_WEB_LOGDIR="$3.logs" sh scripts/build-web.sh
}
if [ "${1:-}" != "--run" ]; then
	webBuild src/examples/mainCampfire.ms wgpu "$OUT/campfire" &
	webBuild tests/integration/webPrograms.ms "gl wgpu" "$OUT"
	wait $!
	cp web/void2d.html "$OUT/campfire/void2d.html"
	for backend in gl wgpu; do
		cp tests/integration/web/runner3d.html "$OUT/$backend/"
		for file in $WEB_FILES; do cp "tests/fixtures/$file" "$OUT/$backend/"; done
	done
fi

runs=""
# addRuns <check> <@backend>: the check as it stands, then once under each of its settings.
addRuns() {
	name=${1%%:*}
	runs="$runs $name$2"
	[ "$1" = "$name" ] && return
	for setting in $(printf '%s' "${1#*:}" | tr ',' ' '); do runs="$runs $name$2:$setting"; done
}
for check in $WEB_CHECKS; do addRuns "$check" ""; done
for check in $WGPU_CHECKS; do addRuns "$check" @wgpu; done

serveDir "$OUT" "$OUT.port"
runnerStatus=0
node scripts/web3d.mjs "http://127.0.0.1:$PORT" $runs > "$OUT.log" 2>&1 || runnerStatus=$?
if git -C "$THREE" cat-file -e "$THREE_COMMIT^{commit}" 2>/dev/null; then
	page="$OUT/physicalThree/gl"
	mkdir -p "$page"
	for file in $THREE_FILES; do
		mkdir -p "$OUT/three/${file%/*}"
		git -C "$THREE" show "$THREE_COMMIT:$file" > "$OUT/three/$file"
	done
	cp tests/integration/web/physicalThree.html "$page/runner3d.html"
	cp tests/fixtures/gltf/physicalPanels.gltf "$page/"
	runs="$runs physicalThree"
	node scripts/web3d.mjs "http://127.0.0.1:$PORT/physicalThree" physicalThree >> "$OUT.log" 2>&1 || runnerStatus=$?
fi
cat "$OUT.log"
# node on Windows does not read an MSYS-style path.
chrome=$(cygpath -m "$CHROME" 2>/dev/null || echo "$CHROME")
lookStatus=0
CHROME="$chrome" node scripts/webPresent.mjs "web3d webgpu campfire" \
	"http://127.0.0.1:$PORT/campfire/void2d.html?wgpu&entry=mainCampfire" "$OUT/campfire.png" || lookStatus=$?
[ "$runnerStatus" -eq 0 ] || exit "$runnerStatus"
total=$(echo $runs | wc -w)
passed=$(grep -c "^RESULT .* PASS$" "$OUT.log" || true)
echo "web3d: $passed of $total runs pass"
[ "$passed" -eq "$total" ] && [ "$lookStatus" -eq 0 ]
