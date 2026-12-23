import { labelOf } from "../types.ms";
import { stop } from "./stop";
import { oglGetError } from "./glCalls";

export function checkError(what: string): void {
	const error = oglGetError();
	if (error != 0) { stop(`${what} raised GL error 0x${error.toString(16)}`); }
}

// A shutdown after the browser restored its context deletes objects of the old one, and each
// leaves an error (sokol_gfx.h _sg_gl_setup_backend, "clear initial GL error state").
export function clearEarlierErrors(): void {
	while (oglGetError() != 0) {}
}

struct UncheckedCall {
	what: string;
	label: string | null;
}

const UNCHECKED_NAMED: int32 = 8;

let uncheckedCount: int32 = 0;
let unchecked: Vec<UncheckedCall> = [];

export function deferGlErrorCheck(what: string, label: string | null): void {
	if (uncheckedCount < UNCHECKED_NAMED) { unchecked.push({ what: what, label: label }); }
	uncheckedCount += 1;
}

export function readDeferredGlError(): void {
	if (uncheckedCount == 0) { return; }
	const error = oglGetError();
	if (error != 0) {
		let named = "";
		for (const call of unchecked) {
			named += `${named == "" ? "" : ", "}${call.what} of ${labelOf(call.label)}`;
		}
		const more = uncheckedCount - (unchecked.length as int32);
		if (more > 0) { named += ` and ${more} more`; }
		stop(
			`GL error 0x${error.toString(16)} raised by one of the ${uncheckedCount} ` +
				`creates and copies since the last read: ${named}`,
		);
	}
	uncheckedCount = 0;
	unchecked.length = 0;
}
