// h3d.mat.Stencil as a value: what each face compares and writes, and the masks.

import { Compare, StencilOp } from "./modes";

// One face of h3d.mat.Stencil: frontTest/frontSTfail/frontDPfail/frontPass.
export struct StencilFace {
	compare: Compare;
	failOp: StencilOp;
	depthFailOp: StencilOp;
	passOp: StencilOp;
}

// h3d.mat.Stencil. Heaps keeps `reference` in maskBits but keys its pipelines on the masks and ops
// alone (`h3d/impl/PipelineCache.hx:304`) and sets it per draw when it changed
// (`h3d/impl/DX12Driver.hx:2516`), so `reference` is outside the key words and a change of it makes
// no pipeline. `RenderState.stencil == null` is stencil testing off, a state apart from any mask.
export struct Stencil {
	front: StencilFace;
	back: StencilFace;
	readMask: uint8;
	writeMask: uint8;
	reference: uint8;
}

// new h3d.mat.Stencil(): keep everything, Always, both masks 0xFF, reference 0.
export function defaults(this typeof Stencil): Stencil {
	const keep: StencilFace = {
		compare: Compare.Always,
		failOp: StencilOp.Keep,
		depthFailOp: StencilOp.Keep,
		passOp: StencilOp.Keep,
	};
	return { front: keep, back: keep, readMask: 0xFF, writeMask: 0xFF, reference: 0 };
}

// Stencil.setOp(stfail, dpfail, pass): both faces.
export function withOps(
	this stencil: Stencil,
	failOp: StencilOp,
	depthFailOp: StencilOp,
	passOp: StencilOp,
): Stencil {
	return {
		...stencil,
		front: { ...stencil.front, failOp: failOp, depthFailOp: depthFailOp, passOp: passOp },
		back: { ...stencil.back, failOp: failOp, depthFailOp: depthFailOp, passOp: passOp },
	};
}

// Stencil.setFunc(f, reference, readMask, writeMask) without the reference, which withReference
// sets: both faces.
export function withFunc(
	this stencil: Stencil,
	compare: Compare,
	readMask: uint8,
	writeMask: uint8,
): Stencil {
	return {
		...stencil,
		front: { ...stencil.front, compare: compare },
		back: { ...stencil.back, compare: compare },
		readMask: readMask,
		writeMask: writeMask,
	};
}

export function withReference(this stencil: Stencil, reference: uint8): Stencil {
	return { ...stencil, reference: reference };
}

function faceToString(face: StencilFace): string {
	return `${face.compare.toString()}/${face.failOp.toString()},` +
		`${face.depthFailOp.toString()},${face.passOp.toString()}`;
}

export function toString(this stencil: Stencil): string {
	return `front=${faceToString(stencil.front)} back=${faceToString(stencil.back)}` +
		` readMask=${stencil.readMask} writeMask=${stencil.writeMask}`;
}
