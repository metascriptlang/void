import { define } from "std/meta";
import { FilterMode, Wrap } from "../../src/gpu/state";
import { makeImage, makeSampler } from "../../src/gpu/door";
import { embedRegister, viewCreate, viewDestroy, viewsDeviceEnsure } from "../../src/host/gpu";

const skipEnsure: string = @comptime { return define("viewsDeviceFirstSkipEnsure"); };

function makeTexturePair(label: string): void {
	const texels: Vec<uint32> = [0xFF0000FF, 0xFF00FF00, 0xFFFF0000, 0xFFFFFFFF];
	if (makeImage(texels, 2, 2) == 0) { throw new Error(`${label}: makeImage returned no image`); }
	if (makeSampler(FilterMode.Linear, Wrap.Clamp) == 0) { throw new Error(`${label}: makeSampler returned no sampler`); }
}

embedRegister((): void => {}, (): void => {});
if (skipEnsure == "") { viewsDeviceEnsure(); }
makeTexturePair("before the first view");
const view = viewCreate(0 as int64, 64, 64, 1.0);
viewDestroy(view);
makeTexturePair("after the last view");
console.log("viewsDeviceFirst ok");
