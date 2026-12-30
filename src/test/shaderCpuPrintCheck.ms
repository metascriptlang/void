import { glslIr, glslLinkedIr } from "../shader/emit";
import { cpuShaderModule } from "../shader/program/cpuModule";
import { Mat4x4f, Vec4f, mat4x4f, vec2f, vec4f } from "../shader/std";
import { Wrap } from "../gpu/state";
import { UiAttributes, UiVaryings, uiColor, uiPlainFs, uiPlainVs, uiVs } from "../void2d/shader2d";
import { GPUCpuProgram, GPUCpuStage, GPUShaderModuleDescriptor } from "../webgpu/types.ms";

const LOCATIONS = 11;
const ZERO: Vec4f = vec4f(0.0);

function uiProgram(): GPUCpuProgram {
	const module: GPUShaderModuleDescriptor = cpuShaderModule(
		"uiPlain",
		glslIr(uiPlainVs),
		glslLinkedIr(uiPlainFs, uiPlainVs),
	);
	return module.cpu;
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
	const stage = new GPUCpuStage(coordinateTexture, one, one);
	for (let i = 0; i < LOCATIONS * 4; i++) {
		stage.attributes.push(0.0);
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
