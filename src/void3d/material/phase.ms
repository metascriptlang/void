import { RenderState, BlendMode } from "../../gpu/state";
import { MaterialKind } from "../materialKind";

// Which of the renderer's pass lists draws the material: the passes h3d.scene.fwd.Renderer
// draws, in this order ("default", "alpha" back to front, "additive"), then the decals of
// h3d.scene.pbr.Renderer, drawn by drawDecals with the scene depth as a texture and no depth
// attachment: Decal, "beforeTonemappingDecal" over the lit colour (Renderer.hx:864), and
// DecalAfterToneMap, "afterTonemappingDecal" over the tone-mapped one (Renderer.hx:873). Then the
// lists drawn with the scene depth attached and tested: BeforeToneMap, "beforeTonemapping" over the
// lit colour, AfterToneMap, "afterTonemapping" over the tone-mapped one, and Overlay, "overlay"
// last (Renderer.hx:702-717).
export enum Phase {
	Opaque,
	Alpha,
	Additive,
	Decal,
	DecalAfterToneMap,
	BeforeToneMap,
	AfterToneMap,
	Overlay,
}

export function isDecalPhase(phase: Phase): boolean {
	return phase == Phase.Decal || phase == Phase.DecalAfterToneMap;
}

export function isTonePhase(phase: Phase): boolean {
	return phase == Phase.BeforeToneMap || isLatePhase(phase);
}

// The phases drawn onto the tone-mapped colour, which a scene program writes encoded and unexposed.
export function isLatePhase(phase: Phase): boolean {
	return phase == Phase.AfterToneMap || phase == Phase.Overlay;
}

// Heaps' Defaults.defaultKillAlphaThreshold, and glTF's alphaCutoff default.
export const DEFAULT_ALPHA_KILL: float32 = 0.5;

// PbrMaterial.set_blendMode: a blended mode writes no depth, so a decal or outline reading the
// scene depth sees the surface behind it; an author opts in with pass.withDepth.
export function passFor(kind: MaterialKind, base: RenderState): RenderState {
	const written: RenderState = base.withDepth(true, base.depthTest);
	const unwritten: RenderState = base.withDepth(false, base.depthTest);
	return match (kind) {
		MaterialKind.Opaque => written.withBlendMode(BlendMode.None),
		MaterialKind.AlphaKill => written.withBlendMode(BlendMode.None),
		MaterialKind.Alpha => unwritten.withBlendMode(BlendMode.Alpha),
		MaterialKind.Add => unwritten.withBlendMode(BlendMode.Add),
		MaterialKind.SoftAdd => unwritten.withBlendMode(BlendMode.SoftAdd),
	};
}

export function phaseFor(kind: MaterialKind): Phase {
	return match (kind) {
		MaterialKind.Opaque => Phase.Opaque,
		MaterialKind.AlphaKill => Phase.Opaque,
		MaterialKind.Alpha => Phase.Alpha,
		MaterialKind.Add => Phase.Additive,
		MaterialKind.SoftAdd => Phase.Additive,
	};
}

// The value the material's block holds at MATERIAL_ALPHA_KILL; 0 cuts nothing.
export function alphaKillFor(kind: MaterialKind): float32 {
	return kind == MaterialKind.AlphaKill ? DEFAULT_ALPHA_KILL : 0.0;
}
