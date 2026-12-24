import { STEP_COUNT } from "../../src/void3d/frameSteps";

export const STEP_NAMES: Vec<string> = [
	"pickMeshLods", "checkItems", "frameBlocks", "collectVisible", "sortByMaterial",
	"sortOthers", "stageCut", "stageRows", "appendRows", "drawLoop",
	"shadowPass", "shadowSetup", "shadowCasters", "beginFrame", "shadowCull", "skinMoved", "skinPose", "skinBounds",
];
if ((STEP_NAMES.length as int32) != STEP_COUNT) {
	console.log(`stepNames: ${STEP_NAMES.length} names for the ${STEP_COUNT} steps of frameSteps.ms`);
	unreachable;
}
