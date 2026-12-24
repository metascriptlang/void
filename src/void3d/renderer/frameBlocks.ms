import { FRAME_ENV_POWER, FRAME_ENV_LEVELS, FRAME_ENV_COS, FRAME_ENV_SIN } from "../gpu3d";
import { Environment, specLevels } from "../environment";
import { Renderer } from "./state";

export function frameTime(time: float64, wrap: float64): float32 {
	if (wrap <= 0.0) { return time as float32; }
	return (time - Math.floor(time / wrap) * wrap) as float32;
}

// h3d.shader.pbr.ToneMapping.set_exposure: exposureExp = Math.exp(exposure).
export function exposureMultiplier(stops: float32): float32 {
	return Math.exp(stops) as float32;
}

export function writeEnvironment(renderer: Renderer): void {
	const environment: Environment | null = renderer.environment;
	if (environment === null) {
		renderer.frameValues[FRAME_ENV_POWER] = 0.0;
		renderer.frameValues[FRAME_ENV_LEVELS] = 0.0;
		renderer.frameValues[FRAME_ENV_COS] = 1.0;
		renderer.frameValues[FRAME_ENV_SIN] = 0.0;
		return;
	}
	renderer.frameValues[FRAME_ENV_POWER] = environment.power * environment.power;
	renderer.frameValues[FRAME_ENV_LEVELS] = environment.specLevels() as float32;
	renderer.frameValues[FRAME_ENV_COS] = Math.cos(environment.rotation as float64) as float32;
	renderer.frameValues[FRAME_ENV_SIN] = Math.sin(environment.rotation as float64) as float32;
}
