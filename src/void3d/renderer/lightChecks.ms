import { Preset, LIGHT_COOKIE, LIGHT_KIND_SPOT } from "../gpu3d";
import { TextureId } from "../texture";
import { Mat4 } from "../../math/math3d";
import { DrawContext, hasTexture } from "../draw";
import {
	SpotShadowError,
	NOT_A_RECORD,
	spotCasters,
	spotShadowView,
	casterRecord,
	recordKind,
} from "../spotShadow";
import { CubeShadowError, cubeCasters, cubeShadowViews } from "../cubeShadow";
import { CameraView } from "../camera";
import { ClusterFrameError, holdsShapedLight, recordCountOf } from "../clusterFrame";
import { RendererError } from "./errors";
import { Renderer } from "./state";

export struct CookieMap {
	texture: TextureId;
	matrix: Mat4;
}

export struct LightsAsked {
	records: int32;
	recordMaps: boolean;
	cookie: CookieMap | null;
}

// pbr/SpotLight.hx generateLightProj and Light.hx screenToUv (157): the cookie spot's camera,
// which is the spot map's (spotShadowView), then NDC to the texture's uv, row 0 at the top as
// an uploaded image's is on every backend.
export function cookieMapOf(view: CameraView): Mat4 {
	const uv: Mat4 = {
		m11: 0.5, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: -0.5, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 1.0, m34: 0.0,
		m41: 0.5, m42: 0.5, m43: 0.0, m44: 1.0,
	};
	return view.viewProj * uv;
}

function castsSpotMap(
	renderer: Renderer,
	lights: Readonly<Span<float32>>,
): Result<boolean, RendererError> {
	const cast: Result<Vec<int32>, SpotShadowError> = spotCasters(lights);
	if (!cast.ok) { return Result.err(RendererError.BadShadowSpot); }
	for (const light of cast.value) {
		if (!spotShadowView(lights, light).ok) { return Result.err(RendererError.BadShadowSpot); }
	}
	if (cast.value.length == 0) { return Result.ok(false); }
	if (renderer.spotShadow === null) { return Result.err(RendererError.SpotShadowUnattached); }
	return Result.ok(true);
}

function castsCubeMap(
	renderer: Renderer,
	lights: Readonly<Span<float32>>,
): Result<boolean, RendererError> {
	const cast: Result<Vec<int32>, CubeShadowError> = cubeCasters(lights);
	if (!cast.ok) { return Result.err(RendererError.BadCubeShadow); }
	for (const light of cast.value) {
		if (!cubeShadowViews(lights, light).ok) { return Result.err(RendererError.BadCubeShadow); }
	}
	if (cast.value.length == 0) { return Result.ok(false); }
	if (renderer.cubeShadow === null) { return Result.err(RendererError.CubeShadowUnattached); }
	return Result.ok(true);
}

function cookieOf(
	context: DrawContext,
	lights: Readonly<Span<float32>>,
): Result<CookieMap | null, RendererError> {
	const spot: int32 = casterRecord(lights, LIGHT_COOKIE);
	if (spot == NOT_A_RECORD || (spot >= 0 && recordKind(lights, spot) != LIGHT_KIND_SPOT)) {
		return Result.err(RendererError.BadCookieSpot);
	}
	if (spot < 0) { return Result.ok(null); }
	const placed: Result<CameraView, SpotShadowError> = spotShadowView(lights, spot);
	if (!placed.ok) { return Result.err(RendererError.BadCookieSpot); }
	const texture: TextureId = {
		store: lights[LIGHT_COOKIE + 1] as int32,
		index: lights[LIGHT_COOKIE + 2] as int32,
		generation: lights[LIGHT_COOKIE + 3] as int32,
	};
	if (!context.hasTexture(texture)) { return Result.err(RendererError.StaleCookie); }
	const cookie: CookieMap = { texture: texture, matrix: cookieMapOf(placed.value) };
	return Result.ok(cookie);
}

export function checkLights(
	renderer: Renderer,
	lights: Readonly<Span<float32>>,
): Result<LightsAsked, RendererError> {
	const counted: Result<int32, ClusterFrameError> = recordCountOf(lights);
	if (!counted.ok) { return Result.err(RendererError.LightBlockLength); }
	if (renderer.preset == Preset.PixelArt && holdsShapedLight(lights)) {
		return Result.err(RendererError.ShapedLightPreset);
	}
	const spots: boolean = try castsSpotMap(renderer, lights);
	const cubes: boolean = try castsCubeMap(renderer, lights);
	const cookie: CookieMap | null = try cookieOf(renderer.context, lights);
	const asked: LightsAsked = {
		records: counted.value,
		recordMaps: spots || cubes || cookie !== null,
		cookie: cookie,
	};
	return Result.ok(asked);
}

export function viewMatches(view: CameraView, camera: Readonly<Span<float32>>): boolean {
	const m: Mat4 = view.viewProj;
	const values: Vec<float32> = [
		m.m11, m.m12, m.m13, m.m14, m.m21, m.m22, m.m23, m.m24,
		m.m31, m.m32, m.m33, m.m34, m.m41, m.m42, m.m43, m.m44,
	];
	for (let i = 0; i < 16; i++) {
		if (values[i] != camera[i]) { return false; }
	}
	return true;
}
