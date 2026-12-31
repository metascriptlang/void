import { glslIr, glslLinkedIr } from "../shader/emit";
import { cpuShaderModule } from "../shader/program/cpuModule";
import { AXIS_X, AXIS_Y, NOTHING, askArea } from "../shader/printCpu/range";
import {
	Mat4x4f,
	Vec4f,
	acos,
	asin,
	builtin,
	ceil,
	cross,
	distance,
	fract,
	inverseSqrt,
	log,
	log2,
	mat4x4f,
	normalize,
	reflect,
	saturate,
	tan,
	transpose,
	trunc,
	upperLeft3x3,
	vec2f,
	vec3f,
	vec4f,
} from "../shader/std";
import { Wrap } from "../gpu/state";
import { UiAttributes, UiVaryings, uiColor, uiPlainFs, uiPlainVs, uiVs } from "../void2d/shader2d";
import { GPUCpuModuleDescriptor, GPUCpuProgram, GPUCpuStage } from "../webgpu/types.ms";

const LOCATIONS = 11;
const ZERO: Vec4f = vec4f(0.0);

function uiProgram(): GPUCpuProgram {
	const module: GPUCpuModuleDescriptor = cpuShaderModule(
		"uiPlain",
		glslIr(uiPlainVs),
		glslLinkedIr(uiPlainFs, uiPlainVs),
		[],
	);
	return module.cpu;
}

// The functions void3d's surfaces call and void2d's do not.
struct MathAttributes {
	corner: Vec4f;
	first: Vec4f;
	second: Vec4f;
	right: Vec4f;
	down: Vec4f;
}

struct MathVaryings {
	vFirst: Vec4f;
	vSecond: Vec4f;
	@builtin(position) clip: Vec4f;
}

function mathVs(input: MathAttributes): MathVaryings {
	return {
		vFirst: input.first + input.right * input.corner.x,
		vSecond: input.second + input.down * input.corner.y,
		clip: input.corner,
	};
}

function mathColor(a: Vec4f, b: Vec4f): Vec4f {
	const n = normalize(a.xyz + vec3f(3.0, 0.0, 0.0));
	const turned = transpose(mat4x4f(a, b, a, b));
	const steps = fract(a.x) + ceil(b.y) + trunc(b.z);
	const curves = log(a.y + 3.0) + log2(b.x + 3.0) + tan(a.z * 0.5) + inverseSqrt(b.w + 3.0);
	return vec4f(
		reflect(b.xyz, n).x + cross(n, b.xyz).y,
		(turned * b).z + (upperLeft3x3(turned) * n).x,
		steps + distance(a.xyz, b.xyz),
		curves + asin(saturate(a.w)) + acos(saturate(b.w)),
	);
}

function mathFs(input: MathVaryings): Vec4f {
	return mathColor(input.vFirst, input.vSecond);
}

function mathProgram(): GPUCpuProgram {
	const module: GPUCpuModuleDescriptor = cpuShaderModule(
		"math",
		glslIr(mathVs),
		glslLinkedIr(mathFs, mathVs),
		[],
	);
	return module.cpu;
}

// Every other instance changes along one side alone, so some squares have an answer to hold.
function setMath(stage: GPUCpuStage, n: int32): void {
	setLane(stage, 0, ZERO);
	setLane(stage, 1, some(-1.0, 1.0));
	setLane(stage, 2, some(-1.0, 1.0));
	setLane(stage, 3, n % 2 == 0 ? ZERO : some(-1.0, 1.0));
	setLane(stage, 4, n % 3 == 0 ? ZERO : some(-1.0, 1.0));
}

// A texture whose texel is the coordinate it is read at.
function coordinateTexture(
	stage: GPUCpuStage,
	_texture: int32,
	_sampler: int32,
	u: float32,
	v: float32,
): void {
	stage.texel[0] = u;
	stage.texel[1] = v;
	stage.texel[2] = 0.0;
	stage.texel[3] = 1.0;
}

function newStage(program: GPUCpuProgram): GPUCpuStage {
	const one = (_stage: GPUCpuStage, _texture: int32): int32 => 1;
	const stage = new GPUCpuStage(
		coordinateTexture,
		(stage, texture, x, y, _layer): void =>
			coordinateTexture(stage, texture, 0, x as float32, y as float32),
		one,
		one,
	);
	for (let i = 0; i < LOCATIONS * 4; i++) {
		stage.attributes.push(0.0);
	}
	while (stage.uniforms.length < 4) {
		stage.uniforms.push(0.0);
	}
	for (const block of program.blocks) {
		while (stage.uniforms.length < block.first + block.floats) {
			stage.uniforms.push(0.0);
		}
	}
	for (let i = 0; i < program.varyings; i++) {
		stage.varyings.push(0.0);
		stage.slopesX.push(0.0);
		stage.slopesY.push(0.0);
		stage.lows.push(0.0);
		stage.highs.push(0.0);
		stage.axes.push(0);
	}
	stage.uniforms[0] = 200.0;
	stage.uniforms[1] = 100.0;
	stage.uniforms[2] = 1.0;
	stage.uniforms[3] = 1.0;
	return stage;
}

let seed: uint32 = 7;
function between(low: float32, high: float32): float32 {
	seed = seed * 1664525 + 1013904223;
	return low + (((seed >> 8) as float32) / 16777216.0) * (high - low);
}

function lane(stage: GPUCpuStage, location: int32): Vec4f {
	const at = location * 4;
	return vec4f(
		stage.attributes[at],
		stage.attributes[at + 1],
		stage.attributes[at + 2],
		stage.attributes[at + 3],
	);
}

function setLane(stage: GPUCpuStage, location: int32, value: Vec4f): void {
	stage.attributes[location * 4] = value.x;
	stage.attributes[location * 4 + 1] = value.y;
	stage.attributes[location * 4 + 2] = value.z;
	stage.attributes[location * 4 + 3] = value.w;
}

function some(low: float32, high: float32): Vec4f {
	return vec4f(between(low, high), between(low, high), between(low, high), between(low, high));
}

// An instance the batcher could write in `mode`: a shadow's margin leaves room for its box, and an
// image reads its whole texture.
function setInstance(stage: GPUCpuStage, mode: int32, n: int32): void {
	const glyph = mode == 2;
	setLane(stage, 0, vec4f(between(0.0, 1.0), between(0.0, 1.0), 0.0, 1.0));
	setLane(stage, 1, vec4f(between(0.5, 2.0), 0.0, 0.0, between(0.5, 2.0)));
	setLane(
		stage,
		2,
		vec4f(between(0.0, 50.0), between(0.0, 50.0), between(60.0, 90.0), between(60.0, 80.0)),
	);
	setLane(stage, 3, glyph ? vec4f(between(0.0, 0.5), 0.1, 0.9, 0.8) : some(0.0, 9.0));
	const even = between(-1.0, 4.0);
	setLane(
		stage,
		4,
		mode == 1
			? vec4f(between(10.0, 20.0), between(10.0, 20.0), between(0.5, 3.0), (n % 2) as float32)
			: vec4f(even, even, n % 3 == 0 ? between(0.0, 4.0) : even, even),
	);
	const fill = mode == 0 && n % 7 == 0 ? (n % 4) as float32 : between(0.0, 1.0);
	const first: float32 = glyph ? -1.0 : mode == 3 ? 0.5 : between(-1.0, 1.0);
	setLane(stage, 5, vec4f(mode as float32, first, fill, mode == 3 ? 0.5 : between(0.0, 1.0)));
	const share: float32 = n % 5 == 0 ? 2.0 : n % 5 == 1 ? 1.0 : n % 5 == 2 ? 0.5 : 0.0;
	setLane(stage, 6, vec4f(between(-4.0, 4.0), between(-4.0, 4.0), between(0.5, 3.0), share));
	setLane(stage, 7, vec4f(-1000.0, -1000.0, 1000.0, 1000.0));
	for (let location = 8; location < LOCATIONS; location++) {
		setLane(stage, location as int32, some(0.0, 1.0));
	}
	if (n % 2 == 0) {
		stage.attributes[43] = 0.0;
	}
}

function furthest(a: Vec4f, b: Readonly<Span<float32>>): float64 {
	return Math.max(
		Math.max(Math.abs(a.x - b[0]), Math.abs(a.y - b[1])),
		Math.max(Math.abs(a.z - b[2]), Math.abs(a.w - b[3])),
	);
}

struct Difference {
	delta: float64;
	lit: int32;
}

function modeDifference(mode: int32, rounds: int32): Difference {
	const program = uiProgram();
	const vertex = program.vertex;
	const fragment = program.fragment;
	if (vertex == null || fragment == null) {
		return { delta: 1.0, lit: 0 };
	}
	const stage = newStage(program);
	const none: Mat4x4f = mat4x4f(ZERO, ZERO, ZERO, ZERO);
	let result: Difference = { delta: 0.0, lit: 0 };
	for (let n = 0; n < rounds; n++) {
		setInstance(stage, mode, n as int32);
		const input: UiAttributes = {
			corner: vec2f(stage.attributes[0], stage.attributes[1]),
			iAffine: lane(stage, 1),
			iOriginSize: lane(stage, 2),
			iUvRadii: lane(stage, 3),
			iBorders: lane(stage, 4),
			iParams0: lane(stage, 5),
			iParams1: lane(stage, 6),
			iClipRect: lane(stage, 7),
			iColorFill: lane(stage, 8),
			iColorBorder: lane(stage, 9),
			iColorExtra: lane(stage, 10),
		};
		const v: UiVaryings = uiVs(input, {
			ui_params: {
				viewport: vec4f(200.0, 100.0, 1.0, 1.0),
				clipU: ZERO,
				clipV: ZERO,
				clipRoundU: ZERO,
				clipRoundV: ZERO,
				clipRadii: ZERO,
				shift: ZERO,
			},
		});
		vertex(stage);
		if (!fragment(stage)) {
			continue;
		}
		const color = uiColor(
			{
				vLocalHalf: v.vLocalHalf,
				vUvAa: v.vUvAa,
				vRadii: v.vRadii,
				vBorders: v.vBorders,
				vParams0: v.vParams0,
				vParams1: v.vParams1,
				vFill: v.vFill,
				vBorder: v.vBorder,
				vExtra: v.vExtra,
				clipDistance: v.clipDistance,
				clipRound: ZERO,
				clipCorners: ZERO,
				vPixel: v.vPixel,
			},
			{
				uiTex: { width: 1, height: 1, texels: [v.vUvAa.x, v.vUvAa.y, 0.0, 1.0] },
				uiSmp: { nearest: true, wrap: Wrap.Clamp },
				ui_fx: {
					gammaRatios: ZERO,
					textParams: ZERO,
					colorMatrix: none,
					colorAdd: ZERO,
					colorKey: ZERO,
					effectParams: ZERO,
				},
			},
		);
		if (stage.color[3] > 0.01) {
			result.lit += 1;
		}
		result.delta = Math.max(result.delta, furthest(color, stage.color));
		result.delta = Math.max(result.delta, furthest(v.vLocalHalf, stage.varyings));
	}
	return result;
}

test "the functions a CPU build makes of ui colour a pixel as the shader's own source does" {
	for (let mode = 0; mode < 6; mode++) {
		const found = modeDifference(mode as int32, 2000);
		if (found.delta > 1.0e-6 || found.lit < 20) {
			console.log(`ui mode ${mode}: ${found.lit} pixels lit, ${found.delta} apart`);
		}
		assert found.delta <= 1.0e-6;
		assert found.lit >= 20;
	}
}

const SIDE = 8;
const SHARED: float64 = 0.26 / 255.0;

struct Plane {
	start: float32[];
	right: float32[];
	down: float32[];
}

function cornerVaryings(
	stage: GPUCpuStage,
	vertex: (stage: GPUCpuStage) => boolean,
	x: float32,
	y: float32,
): float32[] {
	setLane(stage, 0, vec4f(x, y, 0.0, 1.0));
	vertex(stage);
	return stage.varyings.slice();
}

// The varyings of the instance the stage holds, over a quad `width` by `height` pixels.
function planeOf(
	stage: GPUCpuStage,
	vertex: (stage: GPUCpuStage) => boolean,
	width: float32,
	height: float32,
): Plane {
	const start = cornerVaryings(stage, vertex, 0.0, 0.0);
	const right = cornerVaryings(stage, vertex, 1.0, 0.0).map(
		(v, k): float32 => (v - start[k]) / width,
	);
	const down = cornerVaryings(stage, vertex, 0.0, 1.0).map(
		(v, k): float32 => (v - start[k]) / height,
	);
	return { start, right, down };
}

function shadeAt(
	stage: GPUCpuStage,
	fragment: (stage: GPUCpuStage) => boolean,
	p: Plane,
	x: int32,
	y: int32,
): Vec4f | null {
	for (let k = 0; k < p.start.length; k++) {
		stage.varyings[k] = p.start[k] + (x as float32) * p.right[k] + (y as float32) * p.down[k];
		stage.slopesX[k] = p.right[k];
		stage.slopesY[k] = p.down[k];
	}
	if (!fragment(stage)) {
		return null;
	}
	return vec4f(stage.color[0], stage.color[1], stage.color[2], stage.color[3]);
}

function areaAt(
	stage: GPUCpuStage,
	area: (stage: GPUCpuStage) => int32,
	p: Plane,
	x: int32,
	y: int32,
): int32 {
	const far: float32 = (SIDE - 1) as float32;
	for (let k = 0; k < p.start.length; k++) {
		const x0: float32 = (x as float32) * p.right[k];
		const x1: float32 = ((x as float32) + far) * p.right[k];
		const y0: float32 = (y as float32) * p.down[k];
		const y1: float32 = ((y as float32) + far) * p.down[k];
		stage.lows[k] = p.start[k] + Math.min(x0, x1) + Math.min(y0, y1);
		stage.highs[k] = p.start[k] + Math.max(x0, x1) + Math.max(y0, y1);
		stage.axes[k] = (x0 != x1 ? AXIS_X : 0) | (y0 != y1 ? AXIS_Y : 0);
	}
	return askArea(stage, area);
}

function sameColor(a: Vec4f | null, b: Vec4f | null): boolean {
	if (a == null || b == null) {
		return a == null && b == null;
	}
	return furthest(a, [b.x, b.y, b.z, b.w]) <= SHARED;
}

struct Areas {
	wrong: int32;
	same: int32;
	oneAxis: int32;
	both: int32;
}

// Asks about squares over random instances and holds every answer to the pixels themselves.
function areasOf(
	program: GPUCpuProgram,
	set: (stage: GPUCpuStage, n: int32) => void,
	rounds: int32,
): Areas {
	const vertex = program.vertex;
	const fragment = program.fragment;
	const area = program.area;
	let found: Areas = { wrong: 0, same: 0, oneAxis: 0, both: 0 };
	if (vertex == null || fragment == null || area == null) {
		return { wrong: 1, same: 0, oneAxis: 0, both: 0 };
	}
	const stage = newStage(program);
	for (let n = 0; n < rounds; n++) {
		set(stage, n as int32);
		const width = between(40.0, 200.0);
		const height = between(40.0, 200.0);
		const plane = planeOf(stage, vertex, width, height);
		for (let square = 0; square < 20; square++) {
			const x = between(0.0, width - (SIDE as float32)) as int32;
			const y = between(0.0, height - (SIDE as float32)) as int32;
			const on = areaAt(stage, area, plane, x, y);
			const axes = on == NOTHING ? 0 : on & (AXIS_X | AXIS_Y);
			if (axes == (AXIS_X | AXIS_Y)) {
				found.both += 1;
				continue;
			}
			found.same += axes == 0 ? 1 : 0;
			found.oneAxis += axes == 0 ? 0 : 1;
			for (let at = 0; at < SIDE * SIDE; at++) {
				const dx = at % SIDE;
				const dy = at / SIDE;
				const pixel = shadeAt(stage, fragment, plane, x + dx, y + dy);
				const asked =
					on == NOTHING
						? null
						: shadeAt(
								stage,
								fragment,
								plane,
								x + (axes == AXIS_X ? dx : 0),
								y + (axes == AXIS_Y ? dy : 0),
							);
				if (!sameColor(pixel, asked)) {
					found.wrong += 1;
				}
			}
		}
	}
	return found;
}

test "a square a CPU build calls even is even, pixel by pixel" {
	for (let mode = 0; mode < 6; mode++) {
		const found = areasOf(
			uiProgram(),
			(stage, n): void => setInstance(stage, mode as int32, n),
			300,
		);
		if (found.wrong > 0) {
			console.log(`ui mode ${mode}: ${found.wrong} pixels wrong`);
		}
		assert found.wrong == 0;
		assert mode == 2 || mode == 3 || found.same >= 100;
	}
}

test "what a lit surface computes is what the shader's own source computes" {
	const program = mathProgram();
	const vertex = program.vertex;
	const fragment = program.fragment;
	assert vertex != null && fragment != null;
	const stage = newStage(program);
	for (let n = 0; n < 2000; n++) {
		setMath(stage, n as int32);
		vertex(stage);
		assert fragment(stage);
		const color = mathColor(lane(stage, 1), lane(stage, 2));
		assert furthest(color, stage.color) <= 1.0e-5;
	}
	const found = areasOf(program, setMath, 300);
	assert found.wrong == 0;
	assert found.same >= 100 && found.oneAxis >= 100;
}
