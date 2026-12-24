import {
	Vec2f,
	Vec3f,
	Vec4f,
	Vec4i,
	dot,
	length,
	max,
	normalize,
	pow,
	reflect,
	textureLoad,
	textureSampleLevel,
	vec3f,
	vec4f,
	vec4i,
} from "../../shader/std";
import {
	dataTexelOf,
	fragmentClusterOf,
	indexOfWord,
	indexTexelOf,
	recordTexelOf,
} from "../clusterLookup";
import { LitBindings, LitKey } from "./bindings";
import { srgbToLinear } from "./colour";
import { lightWindow, shapedSample } from "./lightShapes";

// Heaps' forward specular for one light (DirLight.hx, PointLight.hx calcLighting with
// enableSpecular): pow(max(dot(reflect(-l, n), v), 0), power) times the material's specular
// colour, `toward` the unit vector to the light and v the unit vector to the camera.
export function forwardSpecularAt(
	normal: Vec3f, toward: Vec3f, position: Vec3f, b: LitBindings,
): Vec3f {
	const specular = b.forwardSpecularMaterialParams.specular;
	const r = normalize(reflect(-toward, normal));
	const view = normalize(b.frameParams.cameraPosition.xyz - position);
	return specular.rgb * pow(max(dot(r, view), 0.0), specular.w);
}

// pbr/Light.hx SpotLight with useCookie (153-159): the position through lightProj
// (cookieMatrix, which the renderer writes with screenToUv folded in), nothing outside the map,
// else the texel's colour times its alpha. The level is 0 because the clustered loop around it is
// not uniform control flow, where WGSL samples without derivatives only.
export function cookieAt(position: Vec3f, b: LitBindings): Vec3f {
	const q = b.lightParams.cookieMatrix * vec4f(position, 1.0);
	if (q.w <= 0.0) {
		return vec3f(0.0);
	}
	const uv = q.xy / q.w;
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
		return vec3f(0.0);
	}
	const texel = textureSampleLevel(b.cookieTexture, b.cookieSampler, uv, 0.0);
	return texel.rgb * texel.a;
}

// The cookie's colour for record `i` and 1 in w when the light block names it as the cookie spot
// (gpu3d.ms LIGHT_COOKIE), else white and 0.
export function recordCookieAt(position: Vec3f, b: LitBindings, key: LitKey, i: int32): Vec4f {
	if (key.noRecordMaps) {
		return vec4f(1.0, 1.0, 1.0, 0.0);
	}
	const named = (i + 1) as float32;
	if (b.lightParams.cookie.x == named) {
		return vec4f(cookieAt(position, b), 1.0);
	}
	return vec4f(1.0, 1.0, 1.0, 0.0);
}

// A record's forward specular toward the point its shape stands for, times its colour, power and
// the window its diffuse takes.
// PENDING3D: forward-specular-every-light
export function recordSpecularAt(
	position: Vec3f, normal: Vec3f, at: Vec4f, tint: Vec4f, shapeA: Vec4f, shapeB: Vec4f,
	shapeC: Vec4f, shapeD: Vec4f, b: LitBindings,
): Vec3f {
	let toward = at.xyz - position;
	let reach = lightWindow(length(toward), tint.a);
	if (shapeA.w > 0.5) {
		const sample = shapedSample(position, at, tint, shapeA, shapeB, shapeC, shapeD);
		toward = sample.xyz;
		reach = sample.w;
	}
	if (reach <= 0.0) {
		return vec3f(0.0);
	}
	return srgbToLinear(tint.rgb) * forwardSpecularAt(normal, normalize(toward), position, b) *
		(reach * at.w);
}

// The record of the fragment's cluster: the offset into the index list, the point light count,
// the spot count.
export function litClusterOf(frag: Vec2f, position: Vec3f, b: LitBindings): Vec4i {
	const cluster = fragmentClusterOf(frag, position, b.lightParams.clusterGrid,
		b.lightParams.clusterFactors, b.lightParams.clusterView);
	return vec4i(textureLoad(b.clusterRecords, dataTexelOf(cluster), 0));
}

export function litLightOf(b: LitBindings, cluster: Vec4i, k: int32): int32 {
	const j = cluster.x + k;
	return indexOfWord(textureLoad(b.clusterRecords, indexTexelOf(j), 0), j);
}

export function litTexelOf(b: LitBindings, light: int32, texel: int32): Vec4f {
	return textureLoad(b.lightRecords, recordTexelOf(light, texel), 0);
}

// Texel 2 of record `light`, whose w is the light's kind: 0, a point, in a program linked for a
// frame that holds no other kind.
export function litShapeOf(b: LitBindings, key: LitKey, light: int32): Vec4f {
	if (key.pointLightsOnly) {
		return vec4f(0.0);
	}
	return litTexelOf(b, light, 2);
}
