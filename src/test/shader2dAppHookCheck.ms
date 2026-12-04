import { programModule, programSource } from "../shader/descriptor";
import { glslIr, glslLinkedIr, glslSegmentIr } from "../shader/emit";
import { irFromText } from "../shader/irText";
import { ShaderTarget } from "../shader/layout";
import { link } from "../shader/link";
import { ShaderModule } from "../shader/ir";
import { Vec2f, Vec4f } from "../shader/std";
import {
	fs,
	plainFs,
	plainVs,
	spriteFs,
	spriteMultiFs,
	spriteMultiPlainFs,
	spriteMultiPlainVs,
	spriteMultiVs,
	spritePlainFs,
	spritePlainVs,
	spriteVs,
	uiFs,
	uiPlainFs,
	uiPlainVs,
	uiVs,
	vs,
} from "../void2d/shader2d";

struct PixelColor {
	color: Vec4f;
	uv: Vec2f;
}

function halve(pixel: PixelColor): PixelColor {
	return { color: pixel.color * 0.5, uv: pixel.uv };
}

const HALVE = glslSegmentIr(halve);

const PROGRAMS: [string, string, string][] = [
	["sprite", glslIr(spriteVs), glslLinkedIr(spriteFs, spriteVs)],
	["spriteMulti", glslIr(spriteMultiVs), glslLinkedIr(spriteMultiFs, spriteMultiVs)],
	["void2d", glslIr(vs), glslLinkedIr(fs, vs)],
	["ui", glslIr(uiVs), glslLinkedIr(uiFs, uiVs)],
	["spritePlain", glslIr(spritePlainVs), glslLinkedIr(spritePlainFs, spritePlainVs)],
	["spriteMultiPlain", glslIr(spriteMultiPlainVs),
		glslLinkedIr(spriteMultiPlainFs, spriteMultiPlainVs)],
	["void2dPlain", glslIr(plainVs), glslLinkedIr(plainFs, plainVs)],
	["uiPlain", glslIr(uiPlainVs), glslLinkedIr(uiPlainFs, uiPlainVs)],
];

const TARGETS = [
	ShaderTarget.Wgsl,
	ShaderTarget.Glsl300es,
	ShaderTarget.Glsl430,
	ShaderTarget.Hlsl5,
	ShaderTarget.Msl,
	ShaderTarget.Spirv,
];

function baseOf(p: [string, string, string]): ShaderModule {
	const m = programModule(p[1], p[2], []);
	if (!m.ok) { throw "internal: " + p[0] + " does not build: " + m.error; }
	return m.value;
}

function segmentOf(): ShaderModule {
	const m = irFromText(HALVE);
	if (!m.ok) { throw "internal: segment does not parse: " + m.error; }
	return m.value;
}

function fragmentOf(m: ShaderModule, target: ShaderTarget, name: string): string {
	const s = programSource(m, target);
	if (!s.ok) { throw "internal: " + name + " does not print: " + s.error; }
	if (s.value.refusal != "") { throw name + " is refused: " + s.value.refusal; }
	return target == ShaderTarget.Spirv ? s.value.fragmentWords.join(",") : s.value.fragmentCode;
}

test "every void2d fragment stage exposes the PixelColor hook site" {
	for (const p of PROGRAMS) {
		const linked = link(baseOf(p), [segmentOf()]);
		assert linked.ok, p[0] + " has no PixelColor hook site: " + linked.error;
	}
}

test "a segment linked at PixelColor changes the fragment every printer writes" {
	for (const p of PROGRAMS) {
		const base = baseOf(p);
		const linked = link(base, [segmentOf()]);
		assert linked.ok, p[0] + " has no PixelColor hook site: " + linked.error;
		for (const target of TARGETS) {
			const name = p[0] + " " + String(target);
			assert fragmentOf(linked.value, target, name) != fragmentOf(base, target, name),
				name + ": the linked fragment prints as the base";
		}
	}
}
