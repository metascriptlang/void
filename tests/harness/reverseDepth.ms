import { ForwardRenderer, setReverseDepth } from "../../src/void3d/forwardRenderer";
import { voidCaptureEnvInt } from "../capture/capture.h";

// VOID_REVERSE_DEPTH=1 draws the program's scene again with its depth turned: the same picture.
export function depthAsAsked(renderer: ForwardRenderer): ForwardRenderer {
	setReverseDepth(renderer, voidCaptureEnvInt("VOID_REVERSE_DEPTH", 0) != 0);
	return renderer;
}
