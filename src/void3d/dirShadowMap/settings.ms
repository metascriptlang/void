import { isCurrent } from "../../gpu/arrayTarget";
import { CasterSet } from "../passList";
import { CascadeConfig, CascadeError, validate } from "../cascades";
import { ShadowKind, ShadowMode, DirShadowMap, stopOnClosed } from "./state";

// Uses Bevy's cascades (setCascades) on the sun, each its own layer; the spot draws one layer and
// the point one per face.
export function setCascades(
	this shadow: DirShadowMap,
	config: CascadeConfig | null,
): Result<int32, CascadeError> {
	if (shadow.closed) { stopOnClosed("setCascades"); }
	if (shadow.kind != ShadowKind.Sun && config !== null) {
		console.log(`void3d: setCascades on a ${shadow.kind.toString()} map: no cascades`);
		unreachable;
	}
	if (config === null) {
		shadow.cascades = null;
		return Result.ok(1);
	}
	if (shadow.mode != ShadowMode.Dynamic) { stopOnCachedCascades(shadow.mode); }
	const count: int32 = try config.validate();
	shadow.cascades = config;
	return Result.ok(count);
}

function stopOnCachedCascades(mode: ShadowMode): void {
	console.log(`void3d: a sun map with cascades in ${mode.toString()} mode; cascades follow ` +
		"the camera every frame, so only Dynamic draws them");
	unreachable;
}

export function setShadowMode(this shadow: DirShadowMap, mode: ShadowMode): void {
	if (shadow.closed) { stopOnClosed("setShadowMode"); }
	if (mode != ShadowMode.Dynamic && shadow.cascades !== null) { stopOnCachedCascades(mode); }
	if (mode != shadow.mode) { shadow.staticCurrent = false; }
	shadow.mode = mode;
}

// The cached part is drawn again on the next drawShadows: call it after a static caster moved,
// was added or removed, or the sun turned. A spot or cube caster that moves needs no call.
export function invalidateStatic(this shadow: DirShadowMap): void {
	if (shadow.closed) { stopOnClosed("invalidateStatic"); }
	shadow.staticCurrent = false;
}

export function redrawsStatic(this shadow: DirShadowMap): boolean {
	if (shadow.mode == ShadowMode.Dynamic) { return false; }
	return !shadow.staticCurrent || !shadow.staticTarget.isCurrent() ||
		shadow.staticTarget.size != shadow.size;
}

// None when the frame samples the cached map as it is.
export function frameCasters(mode: ShadowMode): CasterSet | null {
	return match (mode) {
		ShadowMode.Dynamic => CasterSet.All,
		ShadowMode.Static => null,
		ShadowMode.Mixed => CasterSet.DynamicOnly,
	};
}
