import { GPU_MAX_COLOR_ATTACHMENTS } from "../types.ms";

export struct FramebufferTargets {
	colors: uint32[4];
	slices: int32[4];
	depth: uint32;
	depthStencil: boolean;
}

// glCheckFramebufferStatus waits for the GPU process on WebGL, so a set of attachments is checked
// on its first pass only; a destroyed view takes its sets with it.
let completeTargets: Vec<FramebufferTargets> = [];

export function noteComplete(targets: FramebufferTargets): void { completeTargets.push(targets); }

export function forgetTargets(): void { completeTargets = []; }

export function forgetTargetsOf(view: uint32): void {
	let kept: Vec<FramebufferTargets> = [];
	for (const known of completeTargets) {
		let uses = known.depth == view;
		for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
			uses = uses || known.colors[i] == view;
		}
		if (!uses) { kept.push(known); }
	}
	completeTargets = kept;
}

export function checkedComplete(targets: FramebufferTargets): boolean {
	for (const known of completeTargets) {
		if (sameTargets(known, targets)) { return true; }
	}
	return false;
}

function sameTargets(a: FramebufferTargets, b: FramebufferTargets): boolean {
	if (a.depth != b.depth || a.depthStencil != b.depthStencil) { return false; }
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (a.colors[i] != b.colors[i] || (a.colors[i] != 0 && a.slices[i] != b.slices[i])) {
			return false;
		}
	}
	return true;
}
