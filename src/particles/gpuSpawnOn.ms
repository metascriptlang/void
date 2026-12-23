// The GPU target's init for a system whose spawns stand on what the app placed: gpuExecutor.ms's own with
// the spot read from the mesh's patches, the distance field or the depth buffer (surfaceBlock.ms). A
// system whose shape is numbers alone keeps the smaller kernel.

import { DepthRows } from "./collisionBlock";
import { SdfRows, sdfPoint, sdfTap } from "./fieldBlock";
import { SimInput, bear, shapeAsked, spawns } from "./gpuExecutor";
import { StepBindings } from "./stepBindings";
import { SHAPE_FIELD, SHAPE_MESH, ShapeSpot, placedSpot } from "./shapeBlock";
import { SimParams, spawnSeed } from "./simBlocks";
import {
	FIELD_STEPS, FieldSpot, PATCH_ROWS, Patch, fieldStart, fieldStep, patchDrawn, patchKept, patchSpot, seenPoint, seenSpot, seenTexel,
} from "./surfaceBlock";
import { shaderCompute } from "../shader/program";
import { Vec3f, textureLoad, textureSampleLevel, vec3f, vec4f } from "../shader/std";

function fieldTexel(b: StepBindings, at: Vec3f): float32 {
	return textureSampleLevel(b.distanceField, b.held, at, 0.0).x;
}

export function simInitOnCs(input: SimInput, b: StepBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
	const k = input.id.x;
	if (!spawns(b, s, k)) { return; }
	const shape = shapeAsked(b);
	const seed = spawnSeed(s, k);
	let raw: ShapeSpot = { position: vec3f(0.0, 0.0, 0.0), direction: vec3f(0.0, 0.0, 1.0) };
	if (shape.kind.x == SHAPE_MESH) {
		let at: int32 = patchDrawn(seed, shape.kind.w) * PATCH_ROWS;
		if (!patchKept(seed, b.patches[at].v.w)) { at = (b.patches[at + 1].v.w as int32) * PATCH_ROWS; }
		const patch: Patch = {
			corner: b.patches[at].v, across: b.patches[at + 1].v, along: b.patches[at + 2].v,
			normal: b.patches[at + 3].v, normalAcross: b.patches[at + 4].v, normalAlong: b.patches[at + 5].v,
		};
		raw = patchSpot(patch, seed, shape.kind.y);
	} else if (shape.kind.x == SHAPE_FIELD) {
		const f: SdfRows = {
			toX: b.fields.sdfX, toY: b.fields.sdfY, toZ: b.fields.sdfZ, size: b.fields.sdfSize, center: b.fields.sdfCenter,
		};
		let spot: FieldSpot = { at: fieldStart(seed, f), out: vec3f(0.0, 0.0, 0.0) };
		for (let n = 0; n < FIELD_STEPS; n++) {
			const at = sdfPoint(spot.at, f);
			spot = fieldStep(spot.at, vec4f(
				fieldTexel(b, sdfTap(at, 0)), fieldTexel(b, sdfTap(at, 1)), fieldTexel(b, sdfTap(at, 2)), fieldTexel(b, sdfTap(at, 3)),
			), f, shape.kind.z);
		}
		raw = { position: spot.at, direction: spot.out };
	} else {
		const view: DepthRows = {
			toPixelX: b.view.toPixelX, toPixelY: b.view.toPixelY, toPixelW: b.view.toPixelW,
			toSimX: b.view.toSimX, toSimY: b.view.toSimY, toSimZ: b.view.toSimZ, toSimW: b.view.toSimW,
			viewEye: b.view.viewEye, viewForward: b.view.viewForward, viewScreen: b.view.viewScreen,
		};
		if (!(view.viewScreen.x > 0.0)) { return; }
		const middle = seenTexel(seed, 0, view);
		const right = seenTexel(seed, 1, view);
		const down = seenTexel(seed, 2, view);
		const stored = textureLoad(b.sceneDepth, middle, 0).x;
		if (!(stored < 1.0)) { return; }
		raw = seenSpot(
			seenPoint(middle, stored, view), seenPoint(right, textureLoad(b.sceneDepth, right, 0).x, view),
			seenPoint(down, textureLoad(b.sceneDepth, down, 0).x, view), view,
		);
	}
	const _listed = bear(b, s, k, shape, placedSpot(shape, seed, raw));
}

shaderCompute(simInitOnProgram, simInitOnCs, [64, 1, 1]);

export function spawnOnProgram(): int32 { return simInitOnProgram; }
