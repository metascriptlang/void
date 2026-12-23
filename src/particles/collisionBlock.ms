// What stops a particle on its path, as pure functions both simulation targets run: planes and
// analytic colliders, a signed distance field, and the camera's depth buffer. A shader function
// takes no texture, so a sweep through one is a state: it names the next texel to read, the caller
// reads it.

export {
	DRAW_COLLISION, SURFACE_NONE, SURFACE_SDF, SURFACE_DEPTH, SweepPath, Contact, noContact,
	nearer, contactPoint, collided,
} from "./collisionBlock/contact";
export {
	SURFACE_PLANE, SURFACE_BALL, SURFACE_BOX, COLLIDER_TABLE_SURFACES, COLLIDER_TABLE_ROWS,
	ColliderTable, surfaceDistance, sweepSurface, landed, withOverlap, TriggerBits, triggerBits,
	triggerKills,
} from "./collisionBlock/surfaces";
export { SDF_READS, SdfSweep, sdfSweep, sdfRead, sdfContact } from "./collisionBlock/sdfSweep";
export {
	DepthRows, noDepth, DEPTH_READS, DepthSweep, depthSweep, depthRead, depthContact,
} from "./collisionBlock/depthSweep";
