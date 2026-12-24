import { ForwardRenderer, setReverseDepth } from "../../src/void3d/forwardRenderer";
import { voidCaptureEnvInt } from "../capture/capture.h";

// VOID_REVERSE_DEPTH=1 draws the program's scene again with its depth turned: the same picture.
export const REVERSE_DEPTH: boolean = voidCaptureEnvInt("VOID_REVERSE_DEPTH", 0) != 0;

export function depthAsAsked(renderer: ForwardRenderer): ForwardRenderer {
	setReverseDepth(renderer, REVERSE_DEPTH);
	return renderer;
}
