import {
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	length,
	max,
	normalize,
	textureLoad,
	vec2f,
	vec4f,
} from "../../shader/std";
import {
	CUBE_PCF_OFFSETS,
	CUBE_PCF_SAMPLES,
	PCF_SAMPLES,
	mapCoord,
	mapLit,
	pcfTexelOf,
	poissonOffset,
	poissonRotation,
} from "../shadowLookup";
import { LitBindings, LitKey } from "./bindings";

// h3d.shader.ShadowSampling.sampleShadow with SAMPLING_NONE, on the maps dirShadowMap.ms draws. A
// spot's matrix is perspective, so the product is divided by w (ShadowSampling.hx:49-53); a
// position behind the spot (w <= 0), like a half of the block nobody wrote, reads lit.
// PENDING3D: spot-shadow-behind-lit
export function spotShadowAt(
	position: Vec3f, normal: Vec3f, b: LitBindings, caster: int32,
): float32 {
	const receiver = b.shadowParams.spotReceivers[caster];
	const biased = position + normal * (receiver.x * length(position - receiver.yzw));
	const p = mapCoord(biased, b.shadowParams.spotMatrices[caster]);
	if (p.w < 0.5) {
		return 1.0;
	}
	const size = (b.shadowParams.spotShadow.z + 0.5) as int32;
	const scale = b.shadowParams.spotShadow.w;
	if (scale <= 0.0) {
		const depth = textureLoad(b.spotShadowMap, pcfTexelOf(p, size, vec2f(0.0)), caster, 0).x;
		return mapLit(p.z, depth, b.shadowParams.spotShadow.x, b.shadowParams.spotShadow.y);
	}
	const rotation = poissonRotation(biased);
	let lit: float32 = 0.0;
	for (let tap = 0; tap < PCF_SAMPLES; tap++) {
		const at = pcfTexelOf(p, size, poissonOffset(tap, rotation, scale));
		const depth = textureLoad(b.spotShadowMap, at, caster, 0).x;
		lit = lit + mapLit(p.z, depth, b.shadowParams.spotShadow.x, b.shadowParams.spotShadow.y);
	}
	return lit / (PCF_SAMPLES as float32);
}

export function cubeFaceOf(toPosition: Vec3f): int32 {
	const axes = abs(toPosition);
	if (axes.x >= axes.y && axes.x >= axes.z) {
		return toPosition.x > 0.0 ? 0 : 1;
	}
	if (axes.y >= axes.z) {
		return toPosition.y > 0.0 ? 2 : 3;
	}
	return toPosition.z > 0.0 ? 4 : 5;
}

// Where `toPosition` falls on the map of the face it points into, from the map's first row, by the
// right and up of that face (cubeShadow.ms faceForward and faceUp, 90 degrees).
export function cubeFaceUv(toPosition: Vec3f, face: int32): Vec2f {
	const p = toPosition;
	let across = vec2f(p.x, -p.y);
	if (face == 0) {
		across = vec2f(p.z, -p.y);
	} else if (face == 1) {
		across = vec2f(-p.z, -p.y);
	} else if (face == 2) {
		across = vec2f(-p.x, p.z);
	} else if (face == 3) {
		across = vec2f(-p.x, -p.z);
	} else if (face == 4) {
		across = vec2f(-p.x, -p.y);
	}
	const axes = abs(p);
	return across / max(axes.x, max(axes.y, axes.z)) * 0.5 + 0.5;
}

// Unlike the spot's, CubeShadowMap compares world distances with a world-unit bias
// (isUsingWorldDist, ShadowSampling.compareDepth), so the stored depth is turned back into one.
function cubeTapAt(position: Vec3f, b: LitBindings, caster: int32): float32 {
	const toPosition = position - b.shadowParams.cubeLights[caster].xyz;
	const near = b.shadowParams.cubeLights[caster].w;
	const far = b.shadowParams.cubeRanges[caster].x;
	const axes = abs(toPosition);
	const axis = max(axes.x, max(axes.y, axes.z));
	if (axis <= 0.0) {
		return 1.0;
	}
	const face = cubeFaceOf(toPosition);
	const size = (b.shadowParams.cubeShadow.z + 0.5) as int32;
	const at = pcfTexelOf(vec4f(cubeFaceUv(toPosition, face), 0.0, 1.0), size, vec2f(0.0));
	const depth = textureLoad(b.cubeShadowMap, at, caster * 6 + face, 0).x;
	const distance = length(toPosition);
	const along = near * far / (far - depth * (far - near)) * (distance / axis);
	return mapLit(distance / far, along / far, b.shadowParams.cubeShadow.x / far,
		b.shadowParams.cubeShadow.y);
}

// cubeShadowPcf's taps turn the light-to-receiver direction and keep its distance, each read
// from the face it then points into.
export function cubeShadowAt(
	position: Vec3f, normal: Vec3f, b: LitBindings, caster: int32,
): float32 {
	const scale = b.shadowParams.cubeShadow.w / b.shadowParams.cubeShadow.z;
	const light = b.shadowParams.cubeLights[caster].xyz;
	const at = position + normal * (b.shadowParams.cubeRanges[caster].y * length(position - light));
	const toPosition = at - light;
	const distance = length(toPosition);
	let lit: float32 = 0.0;
	if (!(scale > 0.0) || !(distance > 0.0)) {
		lit = cubeTapAt(at, b, caster);
	} else {
		const direction = toPosition / distance;
		for (let tap = 0; tap < CUBE_PCF_SAMPLES; tap++) {
			const turned = normalize(direction + CUBE_PCF_OFFSETS[tap] * scale);
			lit = lit + cubeTapAt(light + turned * distance, b, caster);
		}
		lit = lit / (CUBE_PCF_SAMPLES as float32);
	}
	return lit;
}

// Which of a map's casters is named `named`, -1 for none of them.
export function casterOf(casters: Vec4f, named: float32): int32 {
	if (casters.x == named) {
		return 0;
	}
	if (casters.y == named) {
		return 1;
	}
	if (casters.z == named) {
		return 2;
	}
	return casters.w == named ? 3 : -1;
}

// A positioned light's shadow (SpotShadow's sampleShadow, DefaultForward.hx:179-191): 1 unless the
// light block names record `i` as one of the spot map's or the cube map's casters.
export function recordShadowAt(
	position: Vec3f,
	normal: Vec3f,
	b: LitBindings,
	key: LitKey,
	i: int32,
): float32 {
	let lit: float32 = 1.0;
	if (key.shadowed) {
		if (key.noRecordMaps) {
			return lit;
		} else {
			const named = (i + 1) as float32;
			const spot = casterOf(b.lightParams.spotCasters, named);
			const cube = casterOf(b.lightParams.cubeCasters, named);
			if (spot >= 0) {
				lit = spotShadowAt(position, normal, b, spot);
			} else if (cube >= 0) {
				lit = cubeShadowAt(position, normal, b, cube);
			}
		}
	}
	return lit;
}
