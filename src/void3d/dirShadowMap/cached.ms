import { Mat4, identity } from "../../math/math3d";
import { DrawItem, writeUniforms } from "../draw";
import { UniformError } from "../uniformPool";
import { CasterSet, collectCasters } from "../passList";
import { CameraBasis } from "../camera";
import { ShadowMode, DirShadowMap, stopOnLostBlocks } from "./state";
import { redrawsStatic, frameCasters } from "./settings";
import { everyLayer, drawLayers } from "./layers";

// The frame's own casters over the cached map, or the cached map as it is; `cached` items were
// drawn into it this frame.
export function drawOverCached(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	bases: Readonly<Span<CameraBasis>>,
	clips: Readonly<Span<Mat4>>,
	cached: int32,
): int32 {
	const casters: CasterSet | null = frameCasters(shadow.mode);
	let total: int32 = cached;
	if (casters === null) {
		const written: Result<int32, UniformError> =
			writeUniforms(shadow.context, shadow.shadowBlock, shadow.shadowValues);
		if (!written.ok) { stopOnLostBlocks(); }
	} else {
		collectCasters(shadow.casters, items, shadow.context.materials, casters);
		total = total + drawLayers(shadow, items, bases, clips, everyLayer(clips), false);
	}
	shadow.casterCount = total;
	return total;
}

// The layers of `clips` whose cached part was drawn from another view, or never: a light that
// moved, or took the place of one that stopped casting.
export function staleLayers(shadow: DirShadowMap, clips: Readonly<Span<Mat4>>): Vec<int32> {
	const kept: int32 =
		shadow.redrawsStatic() || shadow.staticTarget.layers < (clips.length as int32) ?
			0 : shadow.staticClips.length as int32;
	let stale: Vec<int32> = [];
	for (let i = 0; i < (clips.length as int32); i++) {
		if (i >= kept || !sameView(shadow.staticClips[i], clips[i])) { stale.push(i); }
	}
	return stale;
}

function sameView(a: Mat4, b: Mat4): boolean {
	return a.m11 == b.m11 && a.m12 == b.m12 && a.m13 == b.m13 && a.m14 == b.m14 &&
		a.m21 == b.m21 && a.m22 == b.m22 && a.m23 == b.m23 && a.m24 == b.m24 &&
		a.m31 == b.m31 && a.m32 == b.m32 && a.m33 == b.m33 && a.m34 == b.m34 &&
		a.m41 == b.m41 && a.m42 == b.m42 && a.m43 == b.m43 && a.m44 == b.m44;
}

// The spot's or the cube's layers, `lit` when a light casts into them. A cached mode draws the
// static casters into the stale layers alone (Heaps' updateStatic draws all of a light's map).
export function drawLocalLayers(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	bases: Readonly<Span<CameraBasis>>,
	clips: Readonly<Span<Mat4>>,
	lit: boolean,
): int32 {
	const materials = shadow.context.materials;
	shadow.casters.count = 0;
	if (!lit) {
		const cached: boolean = shadow.mode == ShadowMode.Static;
		const cleared: Vec<int32> = cached && !shadow.redrawsStatic() ? [] : everyLayer(clips);
		return drawLayers(shadow, items, bases, clips, cleared, cached);
	}
	if (shadow.mode == ShadowMode.Dynamic) {
		collectCasters(shadow.casters, items, materials);
		return drawLayers(shadow, items, bases, clips, everyLayer(clips), false);
	}
	const stale: Vec<int32> = staleLayers(shadow, clips);
	let drawn: int32 = 0;
	if (stale.length > 0) {
		collectCasters(shadow.casters, items, materials, CasterSet.StaticOnly);
		drawn = drawLayers(shadow, items, bases, clips, stale, true);
		for (const layer of stale) {
			while ((shadow.staticClips.length as int32) <= layer) {
				shadow.staticClips.push(identity());
			}
			shadow.staticClips[layer] = clips[layer];
		}
		shadow.staticCurrent = true;
		shadow.staticRedraws = shadow.staticRedraws + 1;
	}
	return drawOverCached(shadow, items, bases, clips, drawn);
}
