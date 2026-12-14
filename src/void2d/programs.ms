// void2d's programs and their vertex layouts registered with the door, in the order
// Program2D numbers them (displayList.ms): vertex, sprite, ui, blur, spriteMulti, then the
// clip-free variants of vertex, sprite, ui and spriteMulti, and vertex through a homography, which
// reuse those layouts. Locations are the
// attribute locations shader2dModules.ms reflects.
import { DoorAttribute, doorLayout, doorRegisterLayouts, doorRegisterPrograms } from "../gpu/doorGpu.ms";
import {
	blurShaderModule, spriteMultiPlainShaderModule, spriteMultiShaderModule, spritePlainShaderModule,
	spriteShaderModule, uiPlainShaderModule, uiShaderModule, void2dPlainShaderModule,
	void2dProjectiveShaderModule, void2dShaderModule,
} from "./shader2dModules.ms";
import {
	INSTANCE_CORNER_LOCATION, SPRITE_FORMATS, SPRITE_LOCATIONS, UI_FORMATS, UI_LOCATIONS,
} from "./instanceLayout.ms";
import { GPUShaderBinding, GPUShaderModuleDescriptor, GPUVertexFormat } from "../webgpu/types.ms";
import { PROGRAMS_2D, Program2D, SHADER_BLOCK_FLOATS } from "./displayList";

const VERTEX: DoorAttribute[3] = [
	{ location: 0, format: "float32x2", buffer: 0 },
	{ location: 1, format: "float32x2", buffer: 0 },
	{ location: 2, format: "float32x4", buffer: 0 },
];

// The corner, then the instance lanes scripts/instanceLayout.ms generates: formats and locations.
function instanced(
	formats: Readonly<Span<GPUVertexFormat>>,
	locations: Readonly<Span<int32>>,
): DoorAttribute[] {
	const attributes: DoorAttribute[] = [
		{ location: INSTANCE_CORNER_LOCATION, format: "float32x2", buffer: 0 },
	];
	for (let i = 0; i < formats.length; i++) {
		attributes.push({ location: locations[i], format: formats[i], buffer: 1 });
	}
	return attributes;
}

export function spriteAttributes(): DoorAttribute[] {
	return instanced(SPRITE_FORMATS, SPRITE_LOCATIONS);
}

// spriteMulti's slot stream owns vertex buffer 0, so the sprite lanes keep buffer 1 and the corner
// comes from the vertex index (shader2d.ms SPRITE_CORNERS).
export function spriteMultiAttributes(): DoorAttribute[] {
	const attributes: DoorAttribute[] = [
		{ location: INSTANCE_CORNER_LOCATION, format: "float32", buffer: 0 },
	];
	for (let i = 0; i < SPRITE_FORMATS.length; i++) {
		attributes.push({ location: SPRITE_LOCATIONS[i], format: SPRITE_FORMATS[i], buffer: 1 });
	}
	return attributes;
}

export function uiAttributes(): DoorAttribute[] {
	return instanced(UI_FORMATS, UI_LOCATIONS);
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
]);

function void2dModule(index: int32): GPUShaderModuleDescriptor {
	if (index < 0 || index > 9) {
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
		_ => void2dProjectiveShaderModule(), // 9
	};
}

export const programBase: int32 = doorRegisterPrograms(
	void2dModule,
	[
		layoutBase, layoutBase + 1, layoutBase + 2, layoutBase + 3, layoutBase + 4, layoutBase + 5,
		layoutBase + 6, layoutBase + 7, layoutBase + 8, layoutBase + 9,
	],
);

export struct Shader2D {
	index: int32;
}

export const NO_BLOCK_SLOT: int32 = -1;

let shaderNames: Vec<string> = ["void2d"];
let shaderBases: Vec<int32> = [programBase];
let shaderFloats: Vec<int32> = [0];
let blockSlots: Vec<int32> = [];

function stopShader(name: string, why: string): never {
	console.log(`void2d shader '${name}': ${why}`);
	unreachable;
}

function declares(module: GPUShaderModuleDescriptor, b: GPUShaderBinding): boolean {
	for (const own of module.bindings) {
		if (own.kind == b.kind && own.binding == b.binding) { return true; }
	}
	return false;
}

function linkedOf(
	modules: (() => GPUShaderModuleDescriptor)[], program: int32,
): GPUShaderModuleDescriptor {
	const blur: int32 = Program2D.Blur as int32;
	if (program == blur) { return blurShaderModule(); }
	return modules[program < blur ? program : program - 1]();
}

// The app's block is the uniform binding a linked stage declares and void2d's own does not: link
// numbers it past the stage's highest binding, which differs per stage, so each slot is read back.
export function registerShader2d(
	name: string, modules: (() => GPUShaderModuleDescriptor)[],
): Shader2D {
	if ((modules.length as int32) != PROGRAMS_2D - 1) {
		stopShader(name, `${modules.length} linked programs, where void2d has ` +
			`${PROGRAMS_2D - 1} besides its blur`);
	}
	let floats: int32 = -1;
	for (let p: int32 = 0; p < PROGRAMS_2D; p++) {
		let slot: int32 = NO_BLOCK_SLOT;
		let bytes: int32 = 0;
		if (p != (Program2D.Blur as int32)) {
			const base: GPUShaderModuleDescriptor = void2dModule(p);
			const linked: GPUShaderModuleDescriptor = linkedOf(modules, p);
			for (const b of linked.bindings) {
				if (b.kind == null || declares(base, b)) { continue; }
				if (b.kind != "uniform") {
					stopShader(name, `program ${p} binds a ${b.kind} at ${b.binding}; ` +
						"an app shader takes one uniform block, no texture or sampler yet");
				}
				if (slot != NO_BLOCK_SLOT) {
					stopShader(name, `program ${p} binds uniform blocks at ${slot} and ` +
						`${b.binding}; an app shader takes one`);
				}
				slot = b.binding;
				bytes = b.size;
			}
			if (floats >= 0 && bytes / 4 != floats) {
				stopShader(name, `program ${p} sizes its block ${bytes} bytes, ` +
					`another program ${floats * 4}`);
			}
			floats = bytes / 4;
		}
		blockSlots.push(slot);
	}
	if (floats > SHADER_BLOCK_FLOATS) {
		stopShader(name, `a block of ${floats} floats, past the ${SHADER_BLOCK_FLOATS} ` +
			"a block row holds");
	}
	const layouts: int32[] = [];
	for (let p: int32 = 0; p < PROGRAMS_2D; p++) { layouts.push(layoutBase + p); }
	shaderNames.push(name);
	shaderFloats.push(floats);
	shaderBases.push(doorRegisterPrograms(
		(index: int32): GPUShaderModuleDescriptor => linkedOf(modules, index), layouts,
	));
	return { index: (shaderBases.length as int32) - 1 };
}

function requireShader(shader: int32): void {
	if (shader < 0 || shader >= (shaderBases.length as int32)) {
		console.log(`void2d: no registered shader ${shader}`);
		unreachable;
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
