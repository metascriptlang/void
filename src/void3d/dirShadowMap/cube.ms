import { Vec3, Mat4, vec3, vec4, identity } from "../../math/math3d";
import {
	SHADOW_CUBE_BASE,
	SHADOW_CUBE_FACES,
	SHADOW_CUBE_BIAS,
	SHADOW_CUBE_RANGES,
} from "../gpu3d";
import { DrawItem } from "../draw";
import { CameraBasis, CameraView } from "../camera";
import {
	CubeShadowError,
	cubeCasters,
	cubeShadowViews,
	cubePosition,
	cubeNear,
	cubeRange,
} from "../cubeShadow";
import { DirShadowMap, stopOnClosed } from "./state";
import { lightBasis } from "./lightSpace";
import { TEXEL_DIAGONAL, filterScaleOf, writeVec4 } from "./block";
import { drawLocalLayers } from "./cached";

// CubeShadowMap.draw: six faces a casting light, each a layer, or cleared layers with no shadow when
// no light of the light block casts the cube map.
export function drawCubeShadows(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	lights: Readonly<Span<float32>>,
): int32 {
	const casters: Result<Vec<int32>, CubeShadowError> = cubeCasters(lights);
	if (!casters.ok) {
		console.log(`void3d: drawShadows found a cube caster bad (${casters.error.toString()})`);
		unreachable;
	}
	let clips: Vec<Mat4> = [];
	let bases: Vec<CameraBasis> = [];
	for (const light of casters.value) {
		const views: Result<Vec<CameraView>, CubeShadowError> = cubeShadowViews(lights, light);
		if (!views.ok) {
			console.log(
				"void3d: drawShadows found the cube caster unplaceable (" +
					views.error.toString() + ")",
			);
			unreachable;
		}
		for (const view of views.value) {
			clips.push(view.viewProj);
			bases.push(view.basis);
		}
	}
	shadow.packCubes(lights, casters.value);
	while ((clips.length as int32) < SHADOW_CUBE_FACES) {
		clips.push(identity());
		bases.push(lightBasis(vec3(0.0, 0.0, 0.0)));
	}
	shadow.viewProj = clips[0];
	return drawLocalLayers(shadow, items, bases, clips, casters.value.length > 0);
}

// The cube casters' part of the block, the bias in world units: from a caster's position the shader
// finds the face, and from its planes the distance a stored depth stands for.
export function packCubes(
	this shadow: DirShadowMap, lights: Readonly<Span<float32>>, casters: Readonly<Span<int32>>,
): void {
	if (shadow.closed) { stopOnClosed("packCubes"); }
	const normalBias: float32 = shadow.normalBias * 2.0 / (shadow.size as float32) * TEXEL_DIAGONAL;
	for (let k = 0; k < (casters.length as int32); k++) {
		const at: Vec3 = cubePosition(lights, casters[k]);
		writeVec4(shadow.shadowValues, SHADOW_CUBE_BASE + k * 4,
			vec4(at.x, at.y, at.z, cubeNear(lights, casters[k])));
		writeVec4(shadow.shadowValues, SHADOW_CUBE_RANGES + k * 4,
			vec4(cubeRange(lights, casters[k]), normalBias, 0.0, 0.0));
	}
	writeVec4(shadow.shadowValues, SHADOW_CUBE_BIAS, vec4(shadow.bias,
		casters.length > 0 ? shadow.opacity : 0.0, shadow.size as float32, filterScaleOf(shadow)));
}
