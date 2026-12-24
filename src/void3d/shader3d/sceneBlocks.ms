import { Mat4x4f, Vec4f } from "../../shader/std";

// cameraPosition.w: below 0 where the scene's depth runs from 1 at the near plane to 0 at the far
// one. An app's own block holds its near plane there, which a perspective keeps above 0.
export struct VertexParams {
	viewProj: Mat4x4f;
	cameraRight: Vec4f;
	cameraUp: Vec4f;
	cameraPosition: Vec4f;
}

export struct LightParams {
	ambient: Vec4f;
	dirLight: Vec4f;
	dirColor: Vec4f;
	clusterGrid: Vec4f;
	clusterFactors: Vec4f;
	clusterView: Vec4f;
	clusterScreen: Vec4f;
	cookie: Vec4f;
	cookieMatrix: Mat4x4f;
	// The directional lights after the sun, unshadowed, Godot's DirectionalLights array
	// (scene_forward_clustered_inc.glsl:226 @cafc17a): dirCount.x of them, each a direction
	// toward the light and power, then a colour.
	dirCount: Vec4f;
	fillLights: Vec4f[7];
	fillColors: Vec4f[7];
	// gpu3d.ms LIGHT_SPOT_CASTERS and LIGHT_CUBE_CASTERS.
	spotCasters: Vec4f;
	cubeCasters: Vec4f;
}

export struct FrameParams {
	frame: Vec4f;
	cameraPosition: Vec4f;
	envParams: Vec4f;
	// gpu3d.ms FRAME_FOG_*: the distance fog, off at fogRange.w 0.
	fogColor: Vec4f;
	fogGlow: Vec4f;
	fogRange: Vec4f;
	fogInscattering: Vec4f;
}

export struct ShadowParams {
	cascadeMatrices: Mat4x4f[4];
	cascadeFar: Vec4f;
	cascadeInfo: Vec4f;
	cascadeView: Vec4f;
	cascadeFilter: Vec4f;
	spotMatrices: Mat4x4f[4];
	spotReceivers: Vec4f[4];
	spotShadow: Vec4f;
	cubeLights: Vec4f[4];
	cubeRanges: Vec4f[4];
	cubeShadow: Vec4f;
}
