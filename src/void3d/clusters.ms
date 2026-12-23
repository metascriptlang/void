// CPU light clustering for point and spot lights: the view's frustum cut into a grid of tiles by
// depth slices, and each light listed in the clusters it can reach. The grid, the slice maths and
// the Iterative Sphere Refinement are Bevy's (bevy_light/src/cluster/mod.rs, ClusterConfig and
// Clusters::update; cluster/assign.rs, assign_objects_to_clusters), after Persson's Practical
// Clustered Shading and Olsson's logarithmic slicing. Bevy's camera looks down -z with reversed
// clip z; here view space is void3d's: x right, y up, +z forward, and clip z runs 0 at the near
// plane to 1 at the far one, so every depth here is a positive distance along forward.

export {
	ClusterError,
	ClusterLayoutKind,
	ClusterLayout,
	ClusterFarKind,
	ClusterFar,
	ClusterConfig,
	ClusterGrid,
	ClusterFactors,
	defaults,
	gridFor,
	clusterFactors,
	zSliceToDepth,
	depthToZSlice,
} from "./clusters/grid";
export {
	ClusterLightKind,
	ClusterLight,
	ClusterAssignment,
	ClusterScratch,
	create,
	assignLights,
	assignLightsInto,
} from "./clusters/assign";
