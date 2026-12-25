import { stop } from "../stop";
import { releaseSkinJoints } from "../skinJoints";
import { releaseMorphs } from "../morphStore";
import { PassState, contextGeneration, passState } from "../../gpu/door";
import { closeUniformPool, liveRanges } from "../uniformPool";
import { DrawContext, requireOpen } from "./context";
import { liveMeshes, liveMaterials, liveTextures } from "./handles";
import { doom, buryDoomed } from "./doomed";
import { closeStandIns } from "./bindings";
import { closeSamplers } from "./samplers";
import { NO_BUFFER } from "../../gpu/handles";

export function closeContext(context: DrawContext): void {
	context.requireOpen("closeContext");
	if (passState() != PassState.None) { stop("closeContext with a pass open; endPass ends it"); }
	const meshes: int32 = context.liveMeshes();
	const materials: int32 = context.liveMaterials();
	const textures: int32 = context.liveTextures();
	const ranges: int32 = context.uniforms.liveRanges();
	if (meshes + materials + textures + ranges > 0) {
		stopOnLiveHolds(context, meshes, materials, textures, ranges);
	}
	doom(context, context.rowBuffer, context.rowGeneration);
	context.rowBuffer = NO_BUFFER;
	releaseSkinJoints(context.joints);
	releaseMorphs(context.morphs);
	const _buried: int32 = buryDoomed(context, contextGeneration());
	closeStandIns(context);
	closeSamplers(context);
	if (!context.uniforms.closed) { closeUniformPool(context.uniforms); }
	context.closed = true;
}

function stopOnLiveHolds(
	context: DrawContext,
	meshes: int32,
	materials: int32,
	textures: int32,
	ranges: int32,
): void {
	let pins: int32 = 0;
	for (const pinned of context.meshPins) { pins = pins + pinned; }
	for (const pinned of context.materialPins) { pins = pins + pinned; }
	for (const pinned of context.texturePins) { pins = pins + pinned; }
	stop(
		`closeContext with holds still live: meshes ${meshes}, materials ${materials}, ` +
		`textures ${textures}, uniform ranges ${ranges}, pins ${pins}`,
	);
}
