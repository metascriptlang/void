// The stops every owner of GPU handles shares: made under another context, or already destroyed.

import { contextGeneration } from "../door";
import { stop } from "../stop";

export function stopOnOtherContext(
	call: string,
	what: string,
	generation: int32,
	remedy: string,
): never {
	stop(`${call} on a ${what} of GPU context ${generation}; the context is now ` +
		`${contextGeneration()}, and ${remedy}`);
}

export function stopOnReleased(call: string, what: string): never {
	stop(`${call} on a ${what} that was released`);
}
