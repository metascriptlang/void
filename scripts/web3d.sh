#!/bin/sh
# void3d on WebGL2: each readback check built for the browser (build-web.sh, gl backend) and run in
# headless Chrome by scripts/web3d.mjs, judged by its own thresholds as on GL core, not by D3D11
# bytes. WebGPU has no readback in the capture library, so its run is a liveness look: the campfire
# example built for WebGPU must present frames that are not one colour (scripts/webPresent.mjs).
#
#   sh scripts/web3d.sh            build, then run every check in both presets
#   sh scripts/web3d.sh --run      run what out/web3d already holds
set -e
cd "$(dirname "$0")/.."
. scripts/serveDir.sh
OUT=out/web3d
mkdir -p out
CHROME="${CHROME:-$(node scripts/chromePath.mjs)}"

# name:pixel-art setting, or name:- for a check with only the core run.
WEB_CHECKS="alphaKill:VOID_ALPHA_KILL_PIXEL_ART=1,VOID_ALPHA_KILL_SOLID=1 billboardBlend:VOID_BILLBOARD_BLEND_PIXEL_ART=1
	cardTable:- cubeReflection:VOID_CUBE_PIXEL_ART=1 dirShadow:VOID_DIR_SHADOW_PIXEL_ART=1,\
VOID_DIR_SHADOW_CASE=14,VOID_DIR_SHADOW_CASE=14&VOID_DIR_SHADOW_PIXEL_ART=1,\
VOID_DIR_SHADOW_CASE=15,VOID_DIR_SHADOW_CASE=15&VOID_DIR_SHADOW_PIXEL_ART=1,\
VOID_DIR_SHADOW_CASE=14&VOID_DIR_SHADOW_PERSPECTIVE=1,\
VOID_DIR_SHADOW_CASE=15&VOID_DIR_SHADOW_PERSPECTIVE=1,\
VOID_DIR_SHADOW_CASE=16,VOID_DIR_SHADOW_CASE=16&VOID_DIR_SHADOW_PIXEL_ART=1,\
VOID_DIR_SHADOW_CASE=17,VOID_DIR_SHADOW_CASE=16&VOID_DIR_SHADOW_PCF5=1
	mapMaterial:VOID_MAP_PIXEL_ART=1
	materialLodBias:VOID_LOD_BIAS=2,VOID_LOD_BIAS=2&VOID_LOD_LIT=1 materialStencil:-
	movingMaterial:VOID_MOVING_PIXEL_ART=1 mrtBlend:- renderOrder:VOID_RENDER_ORDER_PIXEL_ART=1
	sortLayer:VOID_SORT_LAYER_PIXEL_ART=1 targetTexture:VOID_TARGET_TEXTURE_PRESET=pixelArt
	worldLabel:VOID_WORLD_LABEL_PRESET=pixelArt exposure:VOID_EXPOSURE_PIXEL_ART=1
	copyAlpha:- decal:VOID_DECAL_STENCIL=1 sao:VOID_SAO_OFF=1 fog:VOID_FOG_OFF=1 screenColour:- screenDepth:- graphicsLine:- browserFace:- pbrEffects:- textureBudget:- reverseDepth:- ssr:VOID_REVERSE_DEPTH=1
	forwardOutline:VOID_OUTLINE_FRAMEBUFFER_FACTOR=2,VOID_OUTLINE_STENCIL=1
	particleVisual:VOID_PARTICLE_VISUAL_PIXEL_ART=1 particleMesh:VOID_PARTICLE_MESH_PIXEL_ART=1
	lightShadows:VOID_LIGHT_SHADOW_CASE=1,VOID_LIGHT_SHADOW_CASE=2,VOID_LIGHT_SHADOW_CASE=3,\
VOID_LIGHT_SHADOW_CASE=1&VOID_LIGHT_SHADOW_PCF=1,VOID_LIGHT_SHADOW_SECOND=1,\
VOID_LIGHT_SHADOW_CASE=1&VOID_LIGHT_SHADOW_SECOND=1
	meshLod:VOID_MESH_LOD_INDEX32=1,VOID_MESH_LOD_OUTLINE=1,\
VOID_MESH_LOD_INDEX32=1&VOID_MESH_LOD_OUTLINE=1
	specularTexture:- forwardSpecular:- meshInstances:- skinJoints:- doorBlendModes:- pipelineCacheOwner:- sceneTarget:- storeIdentity:- pictureMask:- nodeDepth:- externalImageCopy:- imageLoad:- gltfLoad:- mipFrame:- anisotropy:- fxaaForward:VOID_FXAA_CASE=1,VOID_FXAA_CASE=2 appEffects:VOID_EFFECTS_HDR=1 blockFrame:- blockImage:- gltfBlocks:- gltfOffFrame:- pictureOffFrame:- physicalMaterials:- particleGpuTarget:- particleCapture:-"
WGPU_CHECKS="externalImageCopy imageLoad gltfLoad mipFrame blockFrame blockImage gltfBlocks gltfOffFrame skinJoints physicalMaterials particleGpuTarget askedPipelines screenDepth pbrEffects textureBudget reverseDepth nodeDepth
	ssr:VOID_REVERSE_DEPTH=1 dirShadow:VOID_DIR_SHADOW_CASE=6,VOID_DIR_SHADOW_PCF5=1"
# name:file, a file a check fetches from beside its page.
WEB_FILES="imageLoad:tests/fixtures/png/alpha2x2.png
	gltfLoad:tests/fixtures/gltf/texturedScene.glb gltfLoad:tests/fixtures/gltf/texturedSplit.gltf
	gltfLoad:tests/fixtures/gltf/texturedSplit.bin gltfLoad:tests/fixtures/gltf/texturedSplit.png
	blockImage:tests/fixtures/ktx2/gradientBc1.ktx2 blockImage:tests/fixtures/ktx2/gradientBc1Zlib.ktx2
	blockImage:tests/fixtures/ktx2/gradientEtc2.ktx2 blockImage:tests/fixtures/ktx2/cut.ktx2
	gltfBlocks:tests/fixtures/gltf/blockWall.gltf gltfBlocks:tests/fixtures/gltf/blockWall.glb
	gltfBlocks:tests/fixtures/ktx2/gradientBc1.ktx2
	gltfOffFrame:tests/fixtures/gltf/texturedScene.glb gltfOffFrame:tests/fixtures/gltf/texturedSplit.gltf
	gltfOffFrame:tests/fixtures/gltf/texturedSplit.bin gltfOffFrame:tests/fixtures/gltf/texturedSplit.png
	gltfOffFrame:tests/fixtures/gltf/meshopt/morphXor.glb
	gltfOffFrame:tests/fixtures/gltf/draco/sequentialRaw.gltf
	gltfOffFrame:tests/fixtures/gltf/draco/sequentialRaw.drc
	pictureOffFrame:tests/fixtures/ktx2/basis/uastcModes.ktx2 pictureOffFrame:tests/fixtures/ktx2/basis/uastcZstd.ktx2
	pictureOffFrame:tests/fixtures/ktx2/basis/etc1sAlpha.ktx2 pictureOffFrame:tests/fixtures/ktx2/basis/etc1sOdd.ktx2
	pictureOffFrame:tests/fixtures/ktx2/basis/bc7Zstd.ktx2 pictureOffFrame:tests/fixtures/exr/dwaa.exr
	pictureOffFrame:tests/fixtures/hdr/runs.hdr
	physicalMaterials:tests/fixtures/gltf/physicalPanels.gltf physicalThree:tests/fixtures/gltf/physicalPanels.gltf"
# The checkout physicalThree.html draws with, at the commit physicalMaterials.ms's table is for.
THREE="${VOID_THREE:-$HOME/projects/three.js}"
THREE_COMMIT=61de141
THREE_FILES="build/three.module.js build/three.core.js examples/jsm/loaders/GLTFLoader.js
	examples/jsm/utils/BufferGeometryUtils.js examples/jsm/utils/SkeletonUtils.js"
copyWebFiles() {
	for file in $WEB_FILES; do
		if [ "${file%%:*}" = "$1" ]; then cp "${file#*:}" "$2/"; fi
	done
}

[ -x "$CHROME" ] || { echo "SKIP web3d: no Chrome at $CHROME"; exit 0; }
command -v python >/dev/null || { echo "SKIP web3d: no python to serve $OUT"; exit 0; }
node --test scripts/web3d.test.mjs

if [ "${1:-}" != "--run" ]; then
	VOID_WEB_ENTRY=src/examples/mainCampfire.ms VOID_WEB_DEST="$OUT/campfire" VOID_WEB_BACKENDS=wgpu \
		sh scripts/build-web.sh > "$OUT.campfire.build.log" 2>&1 \
		|| { echo "FAIL web3d: mainCampfire does not build for WebGPU — see $OUT.campfire.build.log"; exit 1; }
	cp web/void2d.html "$OUT/campfire/void2d.html"
fi

runs=""
for entry in $WEB_CHECKS; do
	name=${entry%%:*}
	settingsCsv=${entry#*:}
	if [ "${1:-}" != "--run" ]; then
		VOID_WEB_ENTRY=tests/integration/$name.ms VOID_WEB_DEST="$OUT/$name" VOID_WEB_BACKENDS=gl \
			sh scripts/build-web.sh > "$OUT.$name.build.log" 2>&1 \
			|| { echo "FAIL web3d: $name does not build for WebGL2 — see $OUT.$name.build.log"; exit 1; }
		cp tests/integration/web/runner3d.html "$OUT/$name/gl/runner3d.html"
		copyWebFiles "$name" "$OUT/$name/gl"
	fi
	runs="$runs $name"
	if [ "$settingsCsv" != "-" ]; then
		for setting in $(printf '%s' "$settingsCsv" | tr ',' ' '); do
			runs="$runs $name:$setting"
		done
	fi
done
for entry in $WGPU_CHECKS; do
	name=${entry%%:*}
	if [ "${1:-}" != "--run" ]; then
		VOID_WEB_ENTRY=tests/integration/$name.ms VOID_WEB_DEST="$OUT/$name" VOID_WEB_BACKENDS=wgpu \
			sh scripts/build-web.sh > "$OUT.$name.wgpu.build.log" 2>&1 \
			|| { echo "FAIL web3d: $name does not build for WebGPU — see $OUT.$name.wgpu.build.log"; exit 1; }
		cp tests/integration/web/runner3d.html "$OUT/$name/wgpu/runner3d.html"
		copyWebFiles "$name" "$OUT/$name/wgpu"
	fi
	runs="$runs $name@wgpu"
	[ "$entry" = "$name" ] && continue
	for setting in $(printf '%s' "${entry#*:}" | tr ',' ' '); do runs="$runs $name@wgpu:$setting"; done
done
if git -C "$THREE" cat-file -e "$THREE_COMMIT^{commit}" 2>/dev/null; then
	if [ "${1:-}" != "--run" ]; then
		mkdir -p "$OUT/physicalThree/gl"
		for file in $THREE_FILES; do
			mkdir -p "$OUT/three/${file%/*}"
			git -C "$THREE" show "$THREE_COMMIT:$file" > "$OUT/three/$file"
		done
		cp tests/integration/web/physicalThree.html "$OUT/physicalThree/gl/runner3d.html"
		copyWebFiles physicalThree "$OUT/physicalThree/gl"
	fi
	runs="$runs physicalThree"
else
	echo "SKIP web3d physicalThree: no three.js $THREE_COMMIT at $THREE"
fi

serveDir "$OUT" "$OUT.port"
runnerStatus=0
node scripts/web3d.mjs "http://127.0.0.1:$PORT" $runs > "$OUT.log" 2>&1 || runnerStatus=$?
cat "$OUT.log"
# node on Windows does not read an MSYS-style path.
chrome=$(cygpath -m "$CHROME" 2>/dev/null || echo "$CHROME")
lookStatus=0
CHROME="$chrome" node scripts/webPresent.mjs "web3d webgpu campfire" \
	"http://127.0.0.1:$PORT/campfire/void2d.html?wgpu&entry=mainCampfire" "$OUT/campfire.png" || lookStatus=$?
[ "$runnerStatus" -eq 0 ] || exit "$runnerStatus"
total=$(echo $runs | wc -w)
passed=$(grep -c "^RESULT .* PASS$" "$OUT.log" || true)
echo "web3d webgl2: $passed of $total runs pass"
[ "$passed" -eq "$total" ] && [ "$lookStatus" -eq 0 ]
