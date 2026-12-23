// The passes that draw one screen material (screenFx.ms) over a whole target or the screen, and
// what a preset checks before it opens one.

import { Vec4 } from "../math/math3d";
import { contextGeneration, endPass } from "../gpu/door";
import {
	ColorAttachment,
	RenderTarget,
	TargetLayout,
	NO_DEPTH,
	SWAPCHAIN_LAYOUT,
	beginPass,
} from "../gpu/target";
import { CameraView } from "./camera";
import {
	DrawContext,
	MaterialId,
	hasMaterial,
	issuedMaterial,
	keepsItsTexture,
	keepsItsUniforms,
} from "./draw";
import { Renderer, RendererError, drawScreen, openScreen } from "./renderer";

export const NO_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

export function drawScreenPass(
	core: Renderer,
	material: MaterialId,
	colors: Readonly<Span<ColorAttachment>>,
	layout: TargetLayout,
): void {
	beginPass(colors, NO_DEPTH);
	const drawn: Result<int32, RendererError> = drawScreen(core, material, layout);
	if (!drawn.ok) { stopOnRefusedPass(drawn.error); }
	endPass();
}

function stopOnRefusedPass(error: RendererError): void {
	console.log(`void3d: a screen pass was refused its material or mesh: ${error.toString()}`);
	unreachable;
}

// Into the screen pass the caller has open: its pipelines are keyed on SWAPCHAIN_LAYOUT.
export function copyToScreen(core: Renderer, material: MaterialId, name: string): void {
	openScreen(core);
	const drawn: Result<int32, RendererError> = drawScreen(core, material, SWAPCHAIN_LAYOUT);
	if (!drawn.ok) { stopOnRefusedCopy(name, drawn.error); }
}

function stopOnRefusedCopy(name: string, error: RendererError): void {
	if (error == RendererError.ForeignMesh || error == RendererError.ForeignMaterial) {
		console.log(`void3d: drawToScreen with a ${name} material or screen mesh of another ` +
			"context");
		unreachable;
	}
	console.log(`void3d: drawToScreen after the preset's ${name} material, texture or screen ` +
		"mesh changed");
	unreachable;
}

export function screenRefusal(
	this context: DrawContext,
	material: MaterialId,
): RendererError | null {
	if (!context.hasMaterial(material)) {
		return context.issuedMaterial(material) ?
			RendererError.StaleMaterial : RendererError.ForeignMaterial;
	}
	if (!context.keepsItsTexture(material)) { return RendererError.TextureReplaced; }
	if (!context.keepsItsUniforms(material)) { return RendererError.UniformsReplaced; }
	return null;
}

export function cameraViewFits(this core: Renderer, width: int32, height: int32): boolean {
	const view: CameraView | null = core.cameraView;
	return view === null || (view.texelWidth == width && view.texelHeight == height);
}

export function isAllocatedAt(this target: RenderTarget, width: int32, height: int32): boolean {
	return target.image != 0 && target.generation == contextGeneration() &&
		target.width == width && target.height == height;
}
