// The screen-space reflections' stages on the CPU, where the depth pyramid has its first level
// alone: a floor before a wall whose colour tells the place on it, against the mirror worked out by
// hand.
import { approx } from "./helpers";
import { Vec3, vec3 } from "../math/math3d";
import { Camera3D, CameraView, ProjectionKind } from "../void3d/camera";
import { Vec2f, Vec4f, mat4x4f, vec4f } from "../shader/std";
import {
	SSR_LEVELS,
	SsrBindings,
	SsrDepthBindings,
	SsrOutput,
	ssrBlurWeight,
	ssrLevelOf,
	ssrMargin,
	ssrNearestFs,
	ssrScreenOf,
	ssrTraceFs,
} from "../void3d/post3d/ssr";
import {
	SSR_EYE,
	SSR_HIT,
	SSR_INVERSE_VIEW_PROJ,
	SSR_MARCH,
	SSR_SIZE,
	SSR_UNIFORM_LENGTH,
	SSR_VIEW_DEPTH,
	SSR_VIEW_PROJ,
	SsrSettings,
	writeSsrBlock,
} from "../void3d/ssr";

const WIDTH: int32 = 48;
const HEIGHT: int32 = 32;
const WALL_Z: float32 = -3.0;
const SMOOTH: float32 = 0.05;

struct Seen {
	depth: float32;
	point: Vec3;
	floor: boolean;
}

struct Picture {
	bindings: SsrBindings;
	view: CameraView;
}

function lens(orthographic: boolean): Camera3D {
	return {
		position: vec3(0.4, 1.5, 4.0),
		yaw: 0.0,
		pitch: 0.25,
		orientation: null,
		nearPlane: 0.5,
		farPlane: 40.0,
		projection: orthographic
			? { kind: ProjectionKind.Orthographic, worldPerTexel: 0.12, snap: false }
			: { kind: ProjectionKind.Perspective, fovY: 1.1 },
	};
}

function depthOf(view: CameraView, at: Vec3): float32 {
	const m = view.viewProj;
	return (
		(at.x * m.m13 + at.y * m.m23 + at.z * m.m33 + m.m43) /
		(at.x * m.m14 + at.y * m.m24 + at.z * m.m34 + m.m44)
	);
}

function unprojected(view: CameraView, x: float32, y: float32, depth: float32): Vec3 {
	const m = view.inverseViewProj;
	const w = x * m.m14 + y * m.m24 + depth * m.m34 + m.m44;
	return vec3(
		(x * m.m11 + y * m.m21 + depth * m.m31 + m.m41) / w,
		(x * m.m12 + y * m.m22 + depth * m.m32 + m.m42) / w,
		(x * m.m13 + y * m.m23 + depth * m.m33 + m.m43) / w,
	);
}

// The floor y = 0, or the wall z = WALL_Z above it, as pixel (x, y) sees them.
function seenAt(view: CameraView, x: int32, y: int32): Seen {
	const ndcX: float32 = (((x as float32) + 0.5) / (WIDTH as float32)) * 2.0 - 1.0;
	const ndcY: float32 = 1.0 - (((y as float32) + 0.5) / (HEIGHT as float32)) * 2.0;
	const from = unprojected(view, ndcX, ndcY, 0.0);
	const to = unprojected(view, ndcX, ndcY, 1.0);
	const down: float32 = from.y / (from.y - to.y);
	const back: float32 = (from.z - WALL_Z) / (from.z - to.z);
	const floor: boolean = down > 0.0 && down < back;
	const point = from + (to - from).scaled(floor ? down : back);
	return { depth: depthOf(view, point), point: point, floor: floor };
}

function pictureOf(
	settings: SsrSettings,
	roughness: float32,
	orthographic: boolean = false,
): Picture {
	const view = lens(orthographic).resolve(WIDTH, HEIGHT);
	if (!view.ok) {
		unreachable;
	}
	const depths: float32[] = [];
	const normals: float32[] = [];
	const colours: float32[] = [];
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) {
			const seen = seenAt(view.value, x, y);
			for (const v of [seen.depth, 0.0 as float32, 0.0 as float32, 1.0 as float32]) {
				depths.push(v);
			}
			for (const v of [
				0.5 as float32,
				(seen.floor ? 1.0 : 0.5) as float32,
				(seen.floor ? 0.5 : 1.0) as float32,
				(seen.floor ? 0.5 + 0.5 * roughness : 1.0) as float32,
			]) {
				normals.push(v);
			}
			for (const v of [
				seen.point.x,
				seen.point.y,
				(seen.floor ? 1.0 : 0.0) as float32,
				1.0 as float32,
			]) {
				colours.push(v);
			}
		}
	}
	let out: Vec<float32> = new Array(SSR_UNIFORM_LENGTH);
	writeSsrBlock(settings, view.value, WIDTH, HEIGHT, 1, out);
	const column = (at: int32): Vec4f => vec4f(out[at], out[at + 1], out[at + 2], out[at + 3]);
	const matrix = (at: int32) =>
		mat4x4f(column(at), column(at + 4), column(at + 8), column(at + 12));
	return {
		view: view.value,
		bindings: {
			ssrNearest: { width: WIDTH, height: HEIGHT, texels: depths },
			ssrNormal: { width: WIDTH, height: HEIGHT, texels: normals },
			ssrFrame: { width: WIDTH, height: HEIGHT, texels: colours },
			ssrFrameSampler: { nearest: false },
			ssrParams: {
				ssrViewProj: matrix(SSR_VIEW_PROJ),
				ssrInverseViewProj: matrix(SSR_INVERSE_VIEW_PROJ),
				ssrViewDepth: column(SSR_VIEW_DEPTH),
				ssrEye: column(SSR_EYE),
				ssrSize: column(SSR_SIZE),
				ssrMarch: column(SSR_MARCH),
				ssrHit: column(SSR_HIT),
			},
		},
	};
}

// Every reflection whole: no fade with the ray's length or toward the edge.
function whole(): SsrSettings {
	return {
		...SsrSettings.defaults(),
		stepCount: 200,
		fadeInExponent: 0.0,
		fadeOutExponent: 0.0,
		marginSize: 0.0,
	};
}

function traced(picture: Picture, x: int32, y: int32): SsrOutput {
	return ssrTraceFs(
		{ position: vec4f((x as float32) + 0.5, (y as float32) + 0.5, 0.0, 1.0) },
		picture.bindings,
	);
}

// Where the mirror at `seen` shows the wall: the line of sight, turned up by the floor.
function mirrored(picture: Picture, seen: Seen, orthographic: boolean): Vec3 {
	const sight = orthographic ? picture.view.basis.forward : seen.point - picture.view.eye;
	return seen.point + vec3(sight.x, -sight.y, sight.z).scaled((WALL_Z - seen.point.z) / sight.z);
}

struct Mirror {
	// How many pixels showed the wall where they should.
	shown: int32;
	fault: string;
}

function faultAt(picture: Picture, x: int32, y: int32, orthographic: boolean): string | null {
	const seen = seenAt(picture.view, x, y);
	const out = traced(picture, x, y).color;
	if (!seen.floor) {
		return out.w == 0.0 ? "" : `(${x}, ${y}) of the wall reflects`;
	}
	const at = mirrored(picture, seen, orthographic);
	const place = ssrScreenOf(picture.bindings, { x: at.x, y: at.y, z: at.z });
	if (place.x < 0.0 || place.x > 1.0 || place.y < 0.0) {
		return out.w == 0.0 ? "" : `(${x}, ${y}) reflects from off the frame`;
	}
	if (place.x < 0.04 || place.x > 0.96 || place.y < 0.04 || at.y < 0.3) {
		return "";
	}
	if (out.w != 1.0) {
		return `(${x}, ${y}) reflects nothing`;
	}
	return Math.abs(out.x - at.x) < 0.25 && Math.abs(out.y - at.y) < 0.25
		? null
		: `(${x}, ${y}) shows (${out.x}, ${out.y}) of the wall, not (${at.x}, ${at.y})`;
}

function mirrorOf(orthographic: boolean): Mirror {
	const picture = pictureOf(whole(), SMOOTH, orthographic);
	let shown: int32 = 0;
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) {
			const fault = faultAt(picture, x, y, orthographic);
			if (fault === null) {
				shown += 1;
			} else if (fault != "") {
				return { shown: shown, fault: fault };
			}
		}
	}
	return { shown: shown, fault: "" };
}

test "a floor shows the place on the wall its mirror does, and nothing from off the frame" {
	const mirror = mirrorOf(false);
	assert mirror.fault == "", mirror.fault;
	assert mirror.shown > 150, `${mirror.shown}`;
}

test "an orthographic camera mirrors along its own direction" {
	const mirror = mirrorOf(true);
	assert mirror.fault == "", mirror.fault;
	assert mirror.shown > 100, `${mirror.shown}`;
}

test "a rough surface reflects nothing, one between fades, and a ray that meets nothing is none" {
	const x: int32 = 24;
	const y: int32 = 20;
	assert seenAt(pictureOf(whole(), SMOOTH).view, x, y).floor;
	assert traced(pictureOf(whole(), 0.7), x, y).color.w == 0.0;
	assert approx(traced(pictureOf(whole(), 0.6), x, y).color.w, 0.5);
	assert traced(pictureOf({ ...whole(), depthTolerance: 0.0 }, 0.4), x, y).color.w == 0.0;
}

test "fewer steps than the ray crosses cells meets nothing" {
	const picture = pictureOf({ ...whole(), stepCount: 2 }, SMOOTH);
	assert traced(picture, 24, 20).color.w == 0.0;
}

test "a level of the pyramid holds the nearest of the texels above, three wide at an odd edge" {
	const texels: float32[] = [];
	for (let i = 0; i < 15; i++) {
		const v: float32 = i == 14 ? 0.1 : i == 4 ? 0.2 : i == 12 ? 0.3 : 0.9;
		for (const c of [v, 0.0 as float32, 0.0 as float32, 1.0 as float32]) {
			texels.push(c);
		}
	}
	const b: SsrDepthBindings = {
		ssrSource: { width: 5, height: 3, texels: texels },
		ssrLevelParams: { ssrLevel: vec4f(5.0, 3.0, 0.0, 0.0) },
	};
	const held = (x: float32): float32 =>
		ssrNearestFs({ position: vec4f(x + 0.5, 0.5, 0.0, 1.0) }, b).x;
	assert approx(held(0.0), 0.3) && approx(held(1.0), 0.1), `${held(0.0)} ${held(1.0)}`;
}

// SSR.main's blurRadius as it is written there, from the cone's length.
function heapsLevel(roughness: float64, reach: float64, side: float64, levels: float64): float64 {
	const a: float64 = 2.0 * Math.tan(roughness * Math.PI * 0.5) * reach;
	const radius: float64 = (a * (Math.sqrt(a * a + 4.0 * reach * reach) - a)) / (4.0 * reach);
	const level: float64 = Math.min(
		Math.max(Math.log2((radius * side) / 16.0 + 1.0), 0.0),
		levels - 1.0,
	);
	return level * Math.pow(Math.min(Math.max(1.25 - reach, 0.0), 1.0), 0.2);
}

test "the level a roughness asks for is Heaps', and none for a mirror" {
	for (const roughness of [0.05, 0.3, 0.6]) {
		for (const reach of [0.01, 0.2, 0.9]) {
			const level = ssrLevelOf(roughness as float32, reach as float32, 1920.0, 11.0);
			assert approx(
				level,
				heapsLevel(roughness, reach, 1920.0, 11.0) as float32,
			), `${roughness} ${reach}: ${level}`;
			assert level <= SSR_LEVELS;
		}
	}
	assert ssrLevelOf(0.001, 0.5, 1920.0, 11.0) == 0.0 && ssrLevelOf(0.3, 0.0, 1920.0, 11.0) == 0.0;
}

test "the blur's weights add up to one, and the margin rises from the frame's edge" {
	let sum: float32 = 0.0;
	for (let i = -3; i <= 3; i++) {
		sum = sum + ssrBlurWeight(i);
	}
	assert Math.abs(sum - 1.0) < 0.00001;
	const size: Vec2f = { x: 200.0, y: 100.0 };
	assert ssrMargin({ x: 0.0, y: 50.0 }, size, 0.1) == 0.0 &&
		ssrMargin({ x: 100.0, y: 50.0 }, size, 0.1) == 1.0;
	const near = ssrMargin({ x: 10.0, y: 50.0 }, size, 0.1);
	assert near > 0.0 && near < 1.0 && approx(near, ssrMargin({ x: 190.0, y: 50.0 }, size, 0.1));
	assert ssrMargin({ x: 1.0, y: 1.0 }, size, 0.0) == 1.0;
}

function accepts(settings: SsrSettings): boolean {
	return settings.valid();
}

test "the settings start as h3d.pass.SSR's and are refused where the trace has no meaning" {
	const made: SsrSettings = SsrSettings.defaults();
	assert made.stepCount == 64 && approx(made.fadeInExponent, 0.2) && made.fadeOutExponent == 2.0;
	assert made.depthTolerance == 0.5 && made.distanceBias == 0.0 && made.distancePowerBias == 1.0;
	assert approx(made.marginSize, 0.1) && accepts(made);
	assert !accepts({ ...made, stepCount: 0 }) && !accepts({ ...made, marginSize: 1.5 });
	assert !accepts({ ...made, depthTolerance: -1.0 }) &&
		!accepts({ ...made, fadeInExponent: Number.NaN as float32 });
}
