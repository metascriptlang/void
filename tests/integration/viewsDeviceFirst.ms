import { define } from "std/meta";
import { FilterMode, Wrap } from "../../src/gpu/state";
import { commit, endPass, makeImage, makeSampler } from "../../src/gpu/door";
import { beginScreenPass } from "../../src/gpu/target";
import { vec4 } from "../../src/math/math3d";
import { embedRegister, viewCreate, viewDestroy, viewFrame, viewsDeviceEnsure } from "../../src/host/gpu";
import { NO_IMAGE, NO_SAMPLER } from "../../src/gpu/handles";

when (linux) {
	import { hostContextMake, hostContextIsCurrent } from "./viewsHostContext.h";
	@passL("-lEGL");
}

const skipEnsure: string = @comptime { return define("viewsDeviceFirstSkipEnsure"); };

function makeTexturePair(label: string): void {
	const texels: Vec<uint32> = [0xFF0000FF, 0xFF00FF00, 0xFFFF0000, 0xFFFFFFFF];
	if (makeImage(texels, 2, 2) == NO_IMAGE) { throw new Error(`${label}: makeImage returned no image`); }
	if (makeSampler(FilterMode.Linear, Wrap.Clamp) == NO_SAMPLER) {
		throw new Error(`${label}: makeSampler returned no sampler`);
	}
}

function hostKeepsItsContext(label: string): void {
	when (linux) {
		if (hostContextIsCurrent() == 0) { throw new Error(`${label}: the host's EGL context is no longer current`); }
	}
}

when (linux) {
	if (hostContextMake() == 0) { throw new Error("no host GLES context on this display"); }
}
embedRegister((): void => {}, (): void => {
	when (linux) {
		if (hostContextIsCurrent() != 0) { throw new Error("a view frame runs on the host's EGL context, not Void's"); }
	}
	beginScreenPass(vec4(0.0, 0.0, 0.0, 1.0));
	endPass();
	commit();
});
if (skipEnsure == "") { viewsDeviceEnsure(); }
hostKeepsItsContext("after viewsDeviceEnsure");
makeTexturePair("before the first view");
hostKeepsItsContext("after textures before the first view");
const view = viewCreate(0 as int64, 64, 64, 1.0);
hostKeepsItsContext("after viewCreate");
viewFrame(view);
hostKeepsItsContext("after a view frame");
viewDestroy(view);
makeTexturePair("after the last view");
hostKeepsItsContext("after textures after the last view");
console.log("PASS views device first: Void's calls before, during and after a view");
