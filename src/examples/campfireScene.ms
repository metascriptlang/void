// The campfire, built as an Object3D tree and drawn from the draw list that tree produces: every
// piece is modelled in its own local space and placed by its node's transform.

export { CampfireError } from "./campfireScene/stage";
export { configureCampfireGreyGround } from "./campfireScene/materials";
export { CampfireTargets, campfireTargets } from "./campfireScene/pieces";
export { configureCampfireFlameAnchor } from "./campfireScene/billboards";
export { configureCampfireParticles } from "./campfireScene/particles";
export { configureCampfireLogSpin } from "./campfireScene/animations";
export { configureCampfire, configureCampfireLookSchedule } from "./campfireScene/look";
export {
	PixelOfError,
	configureCampfireCamera,
	campfirePixelOf,
	campfireTap,
} from "./campfireScene/camera";
export { configureCampfireRebuildAt } from "./campfireScene/rebuild";
export { initCampfire } from "./campfireScene/setup";
export {
	configureCampfireForward,
	frameCampfire,
	prepareCampfire,
	drawCampfireToScreen,
	CampfireStats,
	campfireStats,
} from "./campfireScene/frame";
