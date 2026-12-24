import { LitBindings } from "../void3d/shader3d";
import { SceneLights } from "./lightHelpers";
import { identity, none, white } from "./shaderValues";
import { oneCascade, oneLayer } from "./shadowHelpers";

// The lit shader's bindings under `lights`: a white texel as each map of the surface, shadow maps
// that hide nothing, and nothing in the slots only some programs read. A test spreads them and
// writes its own values after.
export function plainLitBindings(lights: SceneLights): LitBindings {
	const map = white();
	return {
		lightParams: lights.lightParams,
		lightRecords: lights.lightRecords,
		clusterRecords: lights.clusterRecords,
		shadowParams: oneCascade(identity(), none(), identity(), none(), 1.0),
		shadowMap: oneLayer(map),
		spotShadowMap: oneLayer(map),
		cubeShadowMap: oneLayer(map),
		shadowDepthMap: { width: 0, height: 0, layers: 0, texels: [] },
		cookieTexture: { width: 0, height: 0, texels: [] },
		ambientOcclusion: { width: 0, height: 0, texels: [] },
		baseTexture: map,
		baseSampler: { nearest: true },
		backTexture: map,
		dissolveTexture: map,
		dissolveSampler: { nearest: true },
		emissiveTexture: map,
		normalTexture: map,
		metalRoughTexture: map,
		occlusionTexture: map,
		envDiffuse: { size: 0, texels: [] },
		envSpecular: { size: 0, texels: [] },
		reflectionTexture: { size: 0, texels: [] },
		specularTexture: { width: 0, height: 0, texels: [] },
		mapTexture6: { width: 0, height: 0, texels: [] },
	};
}
