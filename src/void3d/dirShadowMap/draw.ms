import { PassState, passState } from "../../gpu/door";
import { stop } from "../stop";
import { DrawItem } from "../draw";
import { ShadowKind, DirShadowMap, stopOnClosed } from "./state";
import { drawSunShadows } from "./sun";
import { drawSpotShadows } from "./spot";
import { drawCubeShadows } from "./cube";

function stopOnPassOpen(): void {
	stop("the shadow pass with a pass already open; it would nest inside it");
}

// DirShadowMap.draw, or SpotShadowMap.draw (SpotShadowMap.hx:107-171) for a map made with
// createSpot: the shadowing spot's perspective view-projection, or a cleared map with no shadow
// when no spot of the light block casts.
export function drawShadows(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
): int32 {
	if (shadow.closed) { stopOnClosed("drawShadows"); }
	if (passState() != PassState.None) { stopOnPassOpen(); }
	return match (shadow.kind) {
		ShadowKind.Sun => drawSunShadows(shadow, items, camera, lights),
		ShadowKind.Spot => drawSpotShadows(shadow, items, lights),
		ShadowKind.Cube => drawCubeShadows(shadow, items, lights),
	};
}
