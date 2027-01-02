// void2d's programs and their vertex layouts registered with the door, in the order
// Program2D numbers them (displayList.ms): vertex, sprite, ui, blur, spriteMulti, then the
// clip-free variants of vertex, sprite, ui and spriteMulti, vertex through a homography, and the
// inside of a covering box, which reuse those layouts. Locations are the
// attribute locations shader2dModules.ms reflects.
import { DoorAttribute, doorLayout, doorRegisterLayouts, doorRegisterReflectedPrograms } from "../gpu/doorGpu.ms";
import {
	INSTANCE_CORNER_LOCATION, SPRITE_FORMATS, SPRITE_LOCATIONS, UI_FORMATS, UI_LOCATIONS,
} from "./instanceLayout.ms";
import { GPUShaderBinding, GPUShaderModuleDescriptor, GPUVertexFormat } from "../webgpu/types.ms";
import {
	MAX_APP_TEXTURES, PROGRAMS_2D, Program2D, SHADER_BLOCK_FLOATS, SHADER_TEXTURE_FLOATS,
	refuseSpriteJoin,
} from "./displayList";
import { stop, stopIn } from "./stop";

when (voidCpu) {
	import {
		blurShaderModule, boxInsideShaderModule, spriteMultiPlainShaderModule, spriteMultiShaderModule, spritePlainShaderModule,
		spriteShaderModule, uiPlainShaderModule, uiShaderModule, void2dPlainShaderModule,
		void2dProjectiveShaderModule, void2dShaderModule,
	} from "./cpuModules.ms";
} else {
	import {
		blurShaderModule, boxInsideShaderModule, spriteMultiPlainShaderModule, spriteMultiShaderModule, spritePlainShaderModule,
		spriteShaderModule, uiPlainShaderModule, uiShaderModule, void2dPlainShaderModule,
		void2dProjectiveShaderModule, void2dShaderModule,
	} from "./shader2dModules.ms";
	import {
		blurShaderReflection, boxInsideShaderReflection, spriteMultiPlainShaderReflection,
		spriteMultiShaderReflection, spritePlainShaderReflection, spriteShaderReflection,
		uiPlainShaderReflection, uiShaderReflection, void2dPlainShaderReflection,
		void2dProjectiveShaderReflection, void2dShaderReflection,
	} from "./shader2dModules.ms";
}

const VERTEX: DoorAttribute[3] = [
	{ location: 0, format: "float32x2", buffer: 0 },
	{ location: 1, format: "float32x2", buffer: 0 },
	{ location: 2, format: "float32x4", buffer: 0 },
];

// The corner, then the instance lanes scripts/instanceLayout.ms generates: formats and locations.
function instanced(
	corner: GPUVertexFormat,
	formats: Readonly<Span<GPUVertexFormat>>,
	locations: Readonly<Span<int32>>,
): DoorAttribute[] {
	const attributes: DoorAttribute[] = [
		{ location: INSTANCE_CORNER_LOCATION, format: corner, buffer: 0 },
	];
	for (let i = 0; i < formats.length; i++) {
		attributes.push({ location: locations[i], format: formats[i], buffer: 1 });
	}
	return attributes;
}

export function spriteAttributes(): DoorAttribute[] {
	return instanced("float32x2", SPRITE_FORMATS, SPRITE_LOCATIONS);
}

// spriteMulti's slot stream owns vertex buffer 0, so the sprite lanes keep buffer 1 and the corner
// comes from the vertex index (shader2d.ms SPRITE_CORNERS).
export function spriteMultiAttributes(): DoorAttribute[] {
	return instanced("float32", SPRITE_FORMATS, SPRITE_LOCATIONS);
}

export function uiAttributes(): DoorAttribute[] {
	return instanced("float32x2", UI_FORMATS, UI_LOCATIONS);
}

const BLUR: DoorAttribute[2] = [
	{ location: 0, format: "float32x2", buffer: 0 },
	{ location: 1, format: "float32x2", buffer: 0 },
];

export const layoutBase: int32 = doorRegisterLayouts([
	doorLayout(VERTEX, ["vertex"]),
	doorLayout(spriteAttributes(), ["vertex", "instance"]),
	doorLayout(uiAttributes(), ["vertex", "instance"]),
	doorLayout(BLUR, ["vertex"]),
	doorLayout(spriteMultiAttributes(), ["instance", "instance"]),
	doorLayout(VERTEX, ["vertex"]),
	doorLayout(spriteAttributes(), ["vertex", "instance"]),
	doorLayout(uiAttributes(), ["vertex", "instance"]),
	doorLayout(spriteMultiAttributes(), ["instance", "instance"]),
	doorLayout(VERTEX, ["vertex"]),
	doorLayout(uiAttributes(), ["vertex", "instance"]),
]);

function void2dModule(index: int32): GPUShaderModuleDescriptor {
	if (index < 0 || index > 10) {
		console.error(`void2dModule: no program ${index}`);
		unreachable;
	}
	return match (index) {
		0 => void2dShaderModule(),
		1 => spriteShaderModule(),
		2 => uiShaderModule(),
		3 => blurShaderModule(),
		4 => spriteMultiShaderModule(),
		5 => void2dPlainShaderModule(),
		6 => spritePlainShaderModule(),
		7 => uiPlainShaderModule(),
		8 => spriteMultiPlainShaderModule(),
		9 => void2dProjectiveShaderModule(),
		_ => boxInsideShaderModule(), // 10
	};
}

// What the door and an app shader's registration read of program `index`: its bindings, with no
// stage built, so a stage is built once, for its shader module.
function void2dReflection(index: int32): GPUShaderModuleDescriptor {
	when (voidCpu) {
		return void2dModule(index);
	} else {
		if (index < 0 || index > 10) {
			console.error(`void2dReflection: no program ${index}`);
			unreachable;
		}
		return match (index) {
			0 => void2dShaderReflection(),
			1 => spriteShaderReflection(),
			2 => uiShaderReflection(),
			3 => blurShaderReflection(),
			4 => spriteMultiShaderReflection(),
			5 => void2dPlainShaderReflection(),
			6 => spritePlainShaderReflection(),
			7 => uiPlainShaderReflection(),
			8 => spriteMultiPlainShaderReflection(),
			9 => void2dProjectiveShaderReflection(),
			_ => boxInsideShaderReflection(), // 10
		};
	}
}

export const programBase: int32 = doorRegisterReflectedPrograms(
	void2dModule,
	void2dReflection,
	[
		layoutBase, layoutBase + 1, layoutBase + 2, layoutBase + 3, layoutBase + 4, layoutBase + 5,
		layoutBase + 6, layoutBase + 7, layoutBase + 8, layoutBase + 9, layoutBase + 10,
	],
);

export struct Shader2D {
	index: int32;
}

export const NO_BLOCK_SLOT: int32 = -1;
const OWN_PROGRAMS: int32 = 2;

let shaderNames: Vec<string> = ["void2d"];
let shaderBases: Vec<int32> = [programBase];
let shaderFloats: Vec<int32> = [0];
let blockSlots: Vec<int32> = [];
let shaderTextures: Vec<int32> = [0];
let viewSlots: Vec<int32> = [];
let samplerSlots: Vec<int32> = [];

function stopShader(name: string, why: string): never {
	stopIn(`shader '${name}'`, why);
}

function declares(module: GPUShaderModuleDescriptor, b: GPUShaderBinding): boolean {
	for (const own of module.bindings) {
		if (own.kind == b.kind && own.binding == b.binding) { return true; }
	}
	return false;
}

// A program no app shader links: void2d draws what it draws itself.
function ownProgram(program: int32): boolean {
	return program == (Program2D.Blur as int32) || program == (Program2D.BoxInside as int32);
}

function linkedOf(
	modules: (() => GPUShaderModuleDescriptor)[], program: int32,
): GPUShaderModuleDescriptor {
	if (ownProgram(program)) { return void2dModule(program); }
	return modules[program < (Program2D.Blur as int32) ? program : program - 1]();
}

export function texturesRefusal(
	program: int32, views: int32, samplers: int32, expected: int32,
): string {
	if (views > MAX_APP_TEXTURES) {
		return `program ${program} binds ${views} textures, past the ${MAX_APP_TEXTURES} a shader takes`;
	}
	if (views > samplers) {
		return `program ${program} binds a texture with no sampler (${views} textures, ` +
			`${samplers} samplers); each texture takes a sampler declared with it`;
	}
	if (samplers > views) {
		return `program ${program} binds a sampler with no texture (${views} textures, ` +
			`${samplers} samplers)`;
	}
	if (expected >= 0 && views != expected) {
		return `program ${program} binds ${views} textures, another program ${expected}`;
	}
	return "";
}

export function blockRefusal(floats: int32, textures: int32): string {
	const room: int32 = SHADER_BLOCK_FLOATS - SHADER_TEXTURE_FLOATS * textures;
	if (floats <= room) { return ""; }
	return `a block of ${floats} floats with ${textures} textures, past the ${room} a block row ` +
		`holds after ${SHADER_TEXTURE_FLOATS} floats per texture`;
}

function hasMultiProgram(program: int32): boolean {
	return program == (Program2D.SpriteMulti as int32) ||
		program == (Program2D.SpriteMultiPlain as int32);
}

// The app's block is the uniform binding a linked stage declares and void2d's own does not: link
// numbers it past the stage's highest binding, which differs per stage, so each slot is read back,
// and so is each app view and sampler, paired in declaration order. spriteMulti reads 15 of a
// stage's 16 textures, so a shader with two or more app textures has no spriteMulti program and its
// sprite runs do not join; those two programs are never read and stand as void2d's own.
export function registerShader2d(
	name: string, modules: (() => GPUShaderModuleDescriptor)[],
): Shader2D {
	if ((modules.length as int32) != PROGRAMS_2D - OWN_PROGRAMS) {
		stopShader(name, `${modules.length} linked programs, where void2d has ` +
			`${PROGRAMS_2D - OWN_PROGRAMS} besides its blur and its box insides`);
	}
	let floats: int32 = -1;
	let textures: int32 = -1;
	const unbuilt: boolean[] = [];
	for (let p: int32 = 0; p < PROGRAMS_2D; p++) {
		let slot: int32 = NO_BLOCK_SLOT;
		let bytes: int32 = 0;
		const views: int32[] = [];
		const samplers: int32[] = [];
		const skip: boolean = ownProgram(p) || (textures >= 2 && hasMultiProgram(p));
		unbuilt.push(skip);
		if (!skip) {
			const base: GPUShaderModuleDescriptor = void2dReflection(p);
			const linked: GPUShaderModuleDescriptor = linkedOf(modules, p);
			for (const b of linked.bindings) {
				if (b.kind == null || declares(base, b)) { continue; }
				if (b.kind == "texture") { views.push(b.binding); continue; }
				if (b.kind == "sampler") { samplers.push(b.binding); continue; }
				if (b.kind != "uniform") {
					stopShader(name, `program ${p} binds a ${b.kind} at ${b.binding}; an app ` +
						"shader takes one uniform block, textures and samplers");
				}
				if (slot != NO_BLOCK_SLOT) {
					stopShader(name, `program ${p} binds uniform blocks at ${slot} and ` +
						`${b.binding}; an app shader takes one`);
				}
				slot = b.binding;
				bytes = b.size;
			}
			const why: string = texturesRefusal(p, views.length as int32, samplers.length as int32,
				textures);
			if (why != "") { stopShader(name, why); }
			if (floats >= 0 && bytes / 4 != floats) {
				stopShader(name, `program ${p} sizes its block ${bytes} bytes, ` +
					`another program ${floats * 4}`);
			}
			floats = bytes / 4;
			textures = views.length as int32;
		}
		blockSlots.push(slot);
		for (let i: int32 = 0; i < MAX_APP_TEXTURES; i++) {
			viewSlots.push(i < (views.length as int32) ? views[i] : NO_BLOCK_SLOT);
			samplerSlots.push(i < (samplers.length as int32) ? samplers[i] : NO_BLOCK_SLOT);
		}
	}
	const tooBig: string = blockRefusal(floats, textures);
	if (tooBig != "") { stopShader(name, tooBig); }
	const layouts: int32[] = [];
	for (let p: int32 = 0; p < PROGRAMS_2D; p++) { layouts.push(layoutBase + p); }
	shaderNames.push(name);
	shaderFloats.push(floats);
	shaderTextures.push(textures);
	shaderBases.push(doorRegisterReflectedPrograms(
		(index: int32): GPUShaderModuleDescriptor =>
			unbuilt[index] ? void2dModule(index) : linkedOf(modules, index),
		(index: int32): GPUShaderModuleDescriptor =>
			unbuilt[index] || ownProgram(index) ? void2dReflection(index) : linkedOf(modules, index),
		layouts,
	));
	const shader: int32 = (shaderBases.length as int32) - 1;
	if (textures >= 2) { refuseSpriteJoin(shader); }
	return { index: shader };
}

function requireShader(shader: int32): void {
	if (shader < 0 || shader >= (shaderBases.length as int32)) {
		stop(`no registered shader ${shader}`);
	}
}

export function shaderCount(): int32 { return shaderBases.length as int32; }

export function shaderName(shader: int32): string {
	requireShader(shader);
	return shaderNames[shader];
}

export function shaderProgramBase(shader: int32): int32 {
	requireShader(shader);
	return shaderBases[shader];
}

export function shaderBlockFloats(shader: int32): int32 {
	requireShader(shader);
	return shaderFloats[shader];
}

export function shaderBlockSlot(shader: int32, program: int32): int32 {
	requireShader(shader);
	return shader == 0 ? NO_BLOCK_SLOT : blockSlots[(shader - 1) * PROGRAMS_2D + program];
}

export function shaderTextureCount(shader: int32): int32 {
	requireShader(shader);
	return shaderTextures[shader];
}

export function shaderViewSlot(shader: int32, program: int32, texture: int32): int32 {
	requireShader(shader);
	return shader == 0 ? NO_BLOCK_SLOT :
		viewSlots[((shader - 1) * PROGRAMS_2D + program) * MAX_APP_TEXTURES + texture];
}

export function shaderSamplerSlot(shader: int32, program: int32, texture: int32): int32 {
	requireShader(shader);
	return shader == 0 ? NO_BLOCK_SLOT :
		samplerSlots[((shader - 1) * PROGRAMS_2D + program) * MAX_APP_TEXTURES + texture];
}
