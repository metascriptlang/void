import { Vec3, Mat4, vec3, vec4, identity } from "../../math/math3d";
import { stop } from "../stop";
import { SHADOW_SPOT_BASE, SHADOW_SPOT_BIAS, SHADOW_SPOT_RECEIVERS } from "../gpu3d";
import { DrawItem } from "../draw";
import { CameraBasis, CameraView } from "../camera";
import { SpotShadowError, spotCasters, spotShadowView } from "../spotShadow";
import { DirShadowMap } from "./state";
import { lightBasis, mapMatrix } from "./lightSpace";
import { TEXEL_DIAGONAL, filterScaleOf, writeVec4 } from "./block";
import { drawLocalLayers } from "./cached";

export function drawSpotShadows(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	lights: Readonly<Span<float32>>,
): int32 {
	const casters: Result<Vec<int32>, SpotShadowError> = spotCasters(lights);
	if (!casters.ok) { stopOnBadCaster(casters.error); }
	let clips: Vec<Mat4> = [];
	let bases: Vec<CameraBasis> = [];
	const map: Mat4 = mapMatrix();
	for (const light of casters.value) {
		const view: Result<CameraView, SpotShadowError> = spotShadowView(lights, light);
		if (!view.ok) { stopOnUnplacedSpot(view.error); }
		const layer: int32 = clips.length as int32;
		const at: int32 = SHADOW_SPOT_BASE + layer * 16;
		(view.value.viewProj * map).writeTo(shadow.shadowValues[at..at + 16], 0);
		const texel: float32 = 2.0 / (view.value.projectionY * (shadow.size as float32));
		const eye: Vec3 = view.value.eye;
		writeVec4(shadow.shadowValues, SHADOW_SPOT_RECEIVERS + layer * 4,
			vec4(shadow.normalBias * texel * TEXEL_DIAGONAL, eye.x, eye.y, eye.z));
		clips.push(view.value.viewProj);
		bases.push(view.value.basis);
	}
	writeVec4(shadow.shadowValues, SHADOW_SPOT_BIAS, vec4(shadow.bias * map.m33,
		casters.value.length > 0 ? shadow.opacity : 0.0, shadow.size as float32,
		filterScaleOf(shadow)));
	if (clips.length == 0) {
		clips.push(identity());
		bases.push(lightBasis(vec3(0.0, 0.0, 0.0)));
	}
	shadow.viewProj = clips[0];
	return drawLocalLayers(shadow, items, bases, clips, casters.value.length > 0);
}

function stopOnBadCaster(error: SpotShadowError): never {
	stop(`drawShadows found a spot caster bad (${error.toString()})`);
}

function stopOnUnplacedSpot(error: SpotShadowError): never {
	stop(`drawShadows found the shadowing spot unplaceable (${error.toString()})`);
}
