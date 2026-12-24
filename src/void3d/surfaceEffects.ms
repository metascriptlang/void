// Heaps' effect shaders for a surface whose stock key has none of them, a pbr one above all, as
// segments an app links onto the rows it draws (appMaterial.ms), as Pass.addShader puts them on
// any pass: AnimatedTexture, ColorKey, AlphaMap under KillAlpha's threshold, DistanceFade. They
// share one block, and a field left 0 turns its effect off.

import {
	Sampler, Texture2d, Vec4f, discard, length, textureSample, vec4f,
} from "../shader/std";
import { FrameParams, LitFaded, LitShaded, SampleUv, SurfaceTexel } from "./shader3d";
import { colorKeyed, dissolveEdgeOver, distanceFade } from "./shader3d/effects";
import { flipbookBlend, flipbookCells } from "./shader3d/surfaceUv";

// Each field as gpu3d.ms MOVING_* lays it out: the flipbook's columns, rows, frames and frames per
// second, then its start time, start frame, loop and blend; the key; the threshold and the edge's
// width; the edge's colour; the near and far ends of the fade.
export struct SurfaceEffects {
	flipbookGrid: Vec4f;
	flipbookPlay: Vec4f;
	colorKey: Vec4f;
	dissolve: Vec4f;
	dissolveEdge: Vec4f;
	distanceFade: Vec4f;
}

export struct SurfaceEffectBindings {
	surfaceEffects: SurfaceEffects;
	frameParams: FrameParams;
}

export struct DissolveEffectBindings {
	surfaceEffects: SurfaceEffects;
	effectNoise: Texture2d;
	effectNoiseSampler: Sampler;
}

export function noSurfaceEffects(): SurfaceEffects {
	const off: Vec4f = { x: 0, y: 0, z: 0, w: 0 };
	return {
		flipbookGrid: off, flipbookPlay: off, colorKey: off,
		dissolve: off, dissolveEdge: off, distanceFade: off,
	};
}

export function playFlipbook(sample: SampleUv, b: SurfaceEffectBindings): SampleUv {
	const grid = b.surfaceEffects.flipbookGrid;
	const play = b.surfaceEffects.flipbookPlay;
	let flipped = sample;
	if (grid.z > 0.0) {
		const time = b.frameParams.frame.x;
		const cell = sample.baseUv / grid.xy;
		const cells = flipbookCells(grid, play, time);
		flipped = {
			baseUv: cell + cells.xy, nextUv: cell + cells.zw, blend: flipbookBlend(grid, play, time),
		};
	}
	return flipped;
}

// On a caster row this reads the base texture only where the row is cut: a keyed surface that
// casts takes a cutout key.
export function keyOutColor(surface: SurfaceTexel, b: SurfaceEffectBindings): SurfaceTexel {
	if (colorKeyed(surface.texel, b.surfaceEffects.colorKey)) { discard(); }
	return surface;
}

export function dissolveSurface(surface: SurfaceTexel, b: DissolveEffectBindings): SurfaceTexel {
	const noise = textureSample(b.effectNoise, b.effectNoiseSampler, surface.surfaceUv).x;
	if (noise < b.surfaceEffects.dissolve.x) { discard(); }
	return { texel: surface.texel, surfaceUv: surface.surfaceUv, noise: noise };
}

// After dissolveSurface, whose noise it reads.
export function colorDissolveEdge(lit: LitShaded, b: DissolveEffectBindings): LitShaded {
	const color = dissolveEdgeOver(
		lit.color, lit.noise, b.surfaceEffects.dissolve, b.surfaceEffects.dissolveEdge);
	return { color: color, uv: lit.uv, noise: lit.noise };
}

// Shows through blending alone, as Heaps' does: the material draws in the alpha phase.
export function fadeWithDistance(faded: LitFaded, b: SurfaceEffectBindings): LitFaded {
	const away = length(faded.worldPosition - b.frameParams.cameraPosition.xyz);
	const fade = distanceFade(away, b.surfaceEffects.distanceFade);
	return {
		color: vec4f(faded.color.rgb, faded.color.a * fade), worldPosition: faded.worldPosition,
	};
}
