import { stop } from "../stop";
import { Preset } from "../gpu3d";
import { Vec3 } from "../../math/math3d";
import { Environment } from "../environment";
import { CameraView } from "../camera";
import { DistanceFog, fogRefusal } from "../fog";
import { ToneMode, Renderer, stopOnClosed } from "./state";

// The renderer bakes an environment that is not baked, or lost its bake to a new GPU context, at
// beginFrame, as Heaps' Environment remakes what was disposed.
export function attachEnvironment(renderer: Renderer, environment: Environment | null): void {
	if (renderer.closed) { stopOnClosed("attachEnvironment"); }
	if (environment !== null && environment.closed) {
		stop("attachEnvironment with an environment that was closed");
	}
	renderer.environment = environment;
	renderer.changed = true;
}

// h3d.scene.Scene.setElapsedTime: what the next beginFrame adds to the time.
export function setElapsedTime(renderer: Renderer, seconds: float64): void {
	if (renderer.closed) { stopOnClosed("setElapsedTime"); }
	renderer.elapsedTime = seconds;
}

export function setTimeWrap(renderer: Renderer, seconds: float64): void {
	if (renderer.closed) { stopOnClosed("setTimeWrap"); }
	if (!(seconds >= 0.0)) { stop(`setTimeWrap with ${seconds} seconds; 0 turns the wrap off`); }
	renderer.timeWrap = seconds;
}

export function setToneMode(renderer: Renderer, mode: ToneMode): void {
	if (renderer.closed) { stopOnClosed("setToneMode"); }
	renderer.toneMode = mode;
	renderer.changed = true;
}

export function setExposure(renderer: Renderer, stops: float32): void {
	if (renderer.closed) { stopOnClosed("setExposure"); }
	if (!Number.isFinite(stops)) {
		stop(`setExposure with ${stops} stops; an exposure is a finite number`);
	}
	renderer.exposure = stops;
	renderer.changed = true;
}

// Null clears it. A fogged frame without an eye (setCameraPosition) is refused.
export function setFog(renderer: Renderer, fog: DistanceFog | null): void {
	if (renderer.closed) { stopOnClosed("setFog"); }
	if (fog !== null) {
		const refusal: string = renderer.preset == Preset.PixelArt ?
			"the pixel-art look has a fog of its own" : fogRefusal(fog);
		if (refusal != "") { stop(`setFog: ${refusal}`); }
	}
	renderer.fog = fog;
	renderer.changed = true;
}

export function setCameraPosition(renderer: Renderer, eye: Vec3): void {
	if (renderer.closed) { stopOnClosed("setCameraPosition"); }
	if (!Number.isFinite(eye.x) || !Number.isFinite(eye.y) || !Number.isFinite(eye.z)) {
		stop(`setCameraPosition with ${eye.x}, ${eye.y}, ${eye.z}; an eye is finite`);
	}
	renderer.cameraPosition = eye;
	renderer.changed = true;
}

export function setCameraView(renderer: Renderer, view: CameraView): void {
	if (renderer.closed) { stopOnClosed("setCameraView"); }
	renderer.cameraView = view;
	renderer.changed = true;
}
