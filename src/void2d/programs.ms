// void2d's programs and their vertex layouts registered with the door, in the order
// Program2D numbers them (displayList.ms): vertex, sprite, ui, blur, spriteMulti, then the
// clip-free variants of vertex, sprite, ui and spriteMulti, which reuse those layouts. Locations are the
// attribute locations shader2dModules.ms reflects.
import { DoorAttribute, doorLayout, doorRegisterLayouts, doorRegisterPrograms } from "../gpu/doorGpu.ms";
import {
	blurShaderModule, spriteMultiPlainShaderModule, spriteMultiShaderModule, spritePlainShaderModule,
	spriteShaderModule, uiPlainShaderModule, uiShaderModule, void2dPlainShaderModule,
	void2dShaderModule,
} from "./shader2dModules.ms";
import {
	INSTANCE_CORNER_LOCATION, SPRITE_FORMATS, SPRITE_LOCATIONS, UI_FORMATS, UI_LOCATIONS,
} from "./instanceLayout.ms";
import { GPUShaderModuleDescriptor, GPUVertexFormat } from "../webgpu/types.ms";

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
]);

function void2dModule(index: int32): GPUShaderModuleDescriptor {
	if (index < 0 || index > 8) {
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
		_ => spriteMultiPlainShaderModule(), // 8
	};
}

export const programBase: int32 = doorRegisterPrograms(
	void2dModule,
	[
		layoutBase, layoutBase + 1, layoutBase + 2, layoutBase + 3, layoutBase + 4, layoutBase + 5,
		layoutBase + 6, layoutBase + 7, layoutBase + 8,
	],
);
