import { UniformBlock } from "../material";
import { DrawItem } from "../draw";
import { DirShadowMap, ShadowKind, drawShadows, carryShadows, isClosed } from "../dirShadowMap";
import { Renderer, stopOnClosed } from "./state";

function stopOnForeignShadow(): void {
	console.log("void3d: attachShadow with a shadow map of another draw context");
	unreachable;
}

function stopOnClosedShadow(call: string): void {
	console.log(`void3d: ${call} with a shadow map that was closed`);
	unreachable;
}

function stopOnWrongShadow(call: string, found: ShadowKind): void {
	console.log(`void3d: ${call} with a ${found.toString()} shadow map; DirShadowMap.create ` +
		"makes the sun's, createSpot the spot's and createCube the point's");
	unreachable;
}

// A caster whose cut follows moving UVs reads the frame's time, as Heaps' shadow pass runs the
// material's UV shaders with the scene's global time.
function castWithFrame(renderer: Renderer, shadow: DirShadowMap | null): void {
	if (shadow !== null) { shadow.globals = [shadow.cameraBlock, renderer.frameBlock]; }
}

function requireOpenShadow(shadow: DirShadowMap | null, call: string): void {
	if (shadow !== null && shadow.isClosed()) { stopOnClosedShadow(call); }
}

export function requireOpenShadows(renderer: Renderer, call: string): void {
	requireOpenShadow(renderer.shadow, call);
	requireOpenShadow(renderer.spotShadow, call);
	requireOpenShadow(renderer.cubeShadow, call);
}

export function attachShadow(renderer: Renderer, shadow: DirShadowMap | null): void {
	if (renderer.closed) { stopOnClosed("attachShadow"); }
	if (shadow !== null && shadow.context !== renderer.context) { stopOnForeignShadow(); }
	if (shadow !== null && shadow.isClosed()) { stopOnClosedShadow("attachShadow"); }
	if (shadow !== null && shadow.kind != ShadowKind.Sun) {
		stopOnWrongShadow("attachShadow", shadow.kind);
	}
	renderer.shadow = shadow;
	castWithFrame(renderer, shadow);
	refreshGlobals(renderer);
	renderer.changed = true;
}

export function attachSpotShadow(renderer: Renderer, shadow: DirShadowMap | null): void {
	if (renderer.closed) { stopOnClosed("attachSpotShadow"); }
	if (shadow !== null && shadow.context !== renderer.context) { stopOnForeignShadow(); }
	if (shadow !== null && shadow.isClosed()) { stopOnClosedShadow("attachSpotShadow"); }
	if (shadow !== null && shadow.kind != ShadowKind.Spot) {
		stopOnWrongShadow("attachSpotShadow", shadow.kind);
	}
	renderer.spotShadow = shadow;
	castWithFrame(renderer, shadow);
	refreshGlobals(renderer);
	renderer.changed = true;
}

export function attachCubeShadow(renderer: Renderer, shadow: DirShadowMap | null): void {
	if (renderer.closed) { stopOnClosed("attachCubeShadow"); }
	if (shadow !== null && shadow.context !== renderer.context) { stopOnForeignShadow(); }
	if (shadow !== null && shadow.isClosed()) { stopOnClosedShadow("attachCubeShadow"); }
	if (shadow !== null && shadow.kind != ShadowKind.Cube) {
		stopOnWrongShadow("attachCubeShadow", shadow.kind);
	}
	renderer.cubeShadow = shadow;
	castWithFrame(renderer, shadow);
	refreshGlobals(renderer);
	renderer.changed = true;
}

// The map whose block reaches the programs: the first of the sun's, the spot's and the point's,
// with the others' parts carried in (dirShadowMap.ms carryShadows).
export function shadowOwner(renderer: Renderer): DirShadowMap | null {
	const sun: DirShadowMap | null = renderer.shadow;
	if (sun !== null) { return sun; }
	const spot: DirShadowMap | null = renderer.spotShadow;
	if (spot !== null) { return spot; }
	return renderer.cubeShadow;
}

function shadowGlobals(renderer: Renderer, frame: UniformBlock): Vec<UniformBlock> {
	const owner: DirShadowMap | null = shadowOwner(renderer);
	if (owner !== null) {
		return [renderer.cameraBlock, renderer.lightBlock, frame, owner.shadowBlock];
	}
	return [renderer.cameraBlock, renderer.lightBlock, frame];
}

function refreshGlobals(renderer: Renderer): void {
	renderer.sceneGlobals = shadowGlobals(renderer, renderer.frameBlock);
	renderer.lateGlobals = shadowGlobals(renderer, renderer.lateFrameBlock);
}

export function drawShadowPass(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
): int32 {
	if (renderer.closed) { stopOnClosed("drawShadowPass"); }
	const shadow: DirShadowMap | null = renderer.shadow;
	const spotShadow: DirShadowMap | null = renderer.spotShadow;
	const cubeShadow: DirShadowMap | null = renderer.cubeShadow;
	let casters: int32 = 0;
	if (shadow !== null) { casters = drawShadows(shadow, items, camera, lights); }
	if (spotShadow !== null) { casters = casters + drawShadows(spotShadow, items, camera, lights); }
	if (cubeShadow !== null) {
		casters = casters + drawShadows(cubeShadow, items, camera, lights);
	}
	const owner: DirShadowMap | null = shadowOwner(renderer);
	if (owner !== null) { carryShadows(owner, spotShadow, cubeShadow); }
	return casters;
}
