import { releaseSkinJoints } from "../skinJoints";
import { PassState, contextGeneration, destroySampler, passState } from "../../gpu/door";
import { closeUniformPool, liveRanges } from "../uniformPool";
import { DrawContext, SAMPLER_SETTINGS, stopOnClosedContext } from "./context";
import { liveMeshes, liveMaterials, liveTextures } from "./handles";
import { doom, buryDoomed } from "./doomed";
import { closeStandIns } from "./bindings";

export function closeContext(context: DrawContext): void {
	if (context.closed) { stopOnClosedContext("closeContext"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeContext with a pass open; endPass ends it");
		unreachable;
	}
	const meshes: int32 = context.liveMeshes();
	const materials: int32 = context.liveMaterials();
	const textures: int32 = context.liveTextures();
	const ranges: int32 = context.uniforms.liveRanges();
	if (meshes + materials + textures + ranges > 0) {
		stopOnLiveHolds(context, meshes, materials, textures, ranges);
	}
	const generation: int32 = contextGeneration();
	doom(context, context.rowBuffer, context.rowGeneration);
	context.rowBuffer = 0;
	releaseSkinJoints(context.joints);
	const _buried: int32 = buryDoomed(context, generation);
	closeStandIns(context);
	if (context.samplerGeneration == generation) {
		for (const sampler of context.samplers) {
			if (sampler != 0) { destroySampler(sampler); }
		}
	}
	for (let i = 0; i < SAMPLER_SETTINGS; i++) { context.samplers[i] = 0; }
	if (context.samplerGeneration == generation) {
		for (const entry of context.mipSamplers) { destroySampler(entry.id); }
	}
	while ((context.mipSamplers.length as int32) > 0) { context.mipSamplers.pop(); }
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
	console.log(
		`void3d: closeContext with holds still live: meshes ${meshes}, materials ${materials}, ` +
		`textures ${textures}, uniform ranges ${ranges}, pins ${pins}`,
	);
	unreachable;
}
