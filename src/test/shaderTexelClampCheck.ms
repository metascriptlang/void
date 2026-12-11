// A texel load is clamped to the texture it reads on every target: layer and level to their counts,
// coordinates to the size at that level. A literal 0 level keeps its text; GLSL ES 3.00, which has
// no textureQueryLevels, reads a computed level's count from a uniform the GL backend sets.

import { mkdir, writeFile } from "std/fs";
import { programModule, stageSource, stageWords } from "../shader/descriptor";
import { glslIr } from "../shader/emit";
import {
	ExprKind, Intrinsic, ShaderExpr, ShaderModule, ShaderStmt, exprOf, irErrors,
} from "../shader/ir";
import { ShaderTarget } from "../shader/layout";
import {
	Texture2d, Texture2dArray, Vec2f, Vec4f, binding, builtin, textureDimensions, textureLoad, vec2f, vec2i,
	vec4f,
} from "../shader/std";

export struct Pixel {
	@builtin(position) position: Vec4f;
}

export struct Corner {
	position: Vec2f;
}

export struct Placed {
	@builtin(position) clip: Vec4f;
}

export struct ClampBindings {
	@binding(0) colour: Texture2d;
	@binding(1) layers: Texture2dArray;
}

export function plainVs(input: Corner): Placed {
	return { clip: vec4f(input.position.x, input.position.y, 0.0, 1.0) };
}

export function steadyFs(input: Pixel, b: ClampBindings): Vec4f {
	const at = vec2i(input.position.xy);
	return textureLoad(b.colour, at, 0) + textureLoad(b.layers, at, at.x, 0);
}

export function levelledFs(input: Pixel, b: ClampBindings): Vec4f {
	const at = vec2i(input.position.xy);
	return textureLoad(b.colour, at, at.y) + textureLoad(b.layers, at, 0, 0);
}

export function sizedFs(input: Pixel, b: ClampBindings): Vec4f {
	const at = vec2i(input.position.xy);
	const size = vec2f(textureDimensions(b.colour, at.y));
	return vec4f(size.x, size.y, 0.0, 1.0);
}

function programOf(fragment: string): ShaderModule {
	const m = programModule(glslIr(plainVs), fragment, []);
	if (!m.ok) { throw new Error("programOf: " + m.error); }
	return m.value;
}

function printed(m: ShaderModule, target: ShaderTarget): string {
	const text = stageSource(m, 1, target);
	return text.ok ? text.value : text.error;
}

test "a texel load at level 0 clamps its layer and coordinates on every target, GLSL ES included" {
	const m = programOf(glslIr(steadyFs));
	const wgsl = printed(m, ShaderTarget.Wgsl);
	assert wgsl.includes("textureNumLayers(layers)") && !wgsl.includes("textureNumLevels"), wgsl;
	const es = printed(m, ShaderTarget.Glsl300es);
	assert es.includes("textureSize(") && !es.includes("textureQueryLevels"), es;
	assert stageWords(m, 1).ok;
}

test "a texel load at a computed level clamps it to the level count, read from a uniform on GLSL ES" {
	const m = programOf(glslIr(levelledFs));
	const wgsl = printed(m, ShaderTarget.Wgsl);
	assert wgsl.includes("textureNumLevels(colour)"), wgsl;
	assert printed(m, ShaderTarget.Msl).includes("colour.get_num_mip_levels()");
	assert printed(m, ShaderTarget.Hlsl5).includes("GetDimensions(0u, ");
	assert printed(m, ShaderTarget.Glsl430).includes("textureQueryLevels(");
	const es = printed(m, ShaderTarget.Glsl300es);
	assert es.includes("uniform highp int colour_SPIRV_Cross_DummySampler_levels;\n") &&
		es.includes("uint(colour_SPIRV_Cross_DummySampler_levels) - 1u") &&
		!es.includes("textureQueryLevels"), es;
	const _out = mkdir("out");
	const _folder = mkdir("out/glslProbe");
	const _written = writeFile("out/glslProbe/texelClampLevelled.es.frag", es);
	assert stageWords(m, 1).ok;
}

function levelCalled(e: ShaderExpr, callee: int32): boolean {
	if (e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.TextureLoad &&
		e.operands.length == 3) {
		e.operands[2] = exprOf(ExprKind.Call, e.operands[2].type, callee, []);
		return true;
	}
	return e.operands.some((o) => levelCalled(o, callee));
}

function stmtsCalled(stmts: ShaderStmt[], callee: int32): boolean {
	return stmts.some((s) => levelCalled(s.expr, callee) || levelCalled(s.target, callee) ||
		stmtsCalled(s.body, callee));
}

test "a size query at a computed level clamps the level to the level count, as a texel load's" {
	const m = programOf(glslIr(sizedFs));
	const wgsl = printed(m, ShaderTarget.Wgsl);
	assert wgsl.includes("textureNumLevels(colour)"), wgsl;
	assert printed(m, ShaderTarget.Msl).includes("colour.get_num_mip_levels()");
	assert printed(m, ShaderTarget.Glsl430).includes("textureQueryLevels(");
	const es = printed(m, ShaderTarget.Glsl300es);
	assert es.includes("uniform highp int colour_SPIRV_Cross_DummySampler_levels;\n") &&
		!es.includes("textureQueryLevels"), es;
	assert stageWords(m, 1).ok;
}

test "a texel load whose level calls a function is refused, since the clamp reads the level twice" {
	let m = programOf(glslIr(levelledFs));
	const fragment = m.entries[1].functionIndex;
	assert stmtsCalled(m.functions[fragment].body, m.entries[0].functionIndex);
	assert irErrors(m).some((e) => e.endsWith("bind the level to a const first"));
}
