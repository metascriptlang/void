import { Vec3f, Vec4f, normalize, reflect, textureSample, vec4f } from "../../shader/std";
import { LitBindings, LitKey, UnlitBindings } from "./bindings";

// Heaps' CubeMap (h3d/shader/CubeMap.hx:10-20): the colour's rgb times the material's cube texel
// along the normal, or along the view reflected in it.
export function cubeMapped(
	b: LitBindings,
	key: LitKey,
	color: Vec4f,
	n: Vec3f,
	position: Vec3f,
): Vec4f {
	const at = cubeDirection(key, n, position, b.frameParams.cameraPosition.xyz);
	return vec4f(color.rgb * textureSample(b.reflectionTexture, b.reflectionSampler, at).rgb,
		color.a);
}

export function cubeMapped(
	b: UnlitBindings,
	key: LitKey,
	color: Vec4f,
	n: Vec3f,
	position: Vec3f,
): Vec4f {
	const at = cubeDirection(key, n, position, b.frameParams.cameraPosition.xyz);
	return vec4f(color.rgb * textureSample(b.reflectionTexture, b.reflectionSampler, at).rgb,
		color.a);
}

function cubeDirection(key: LitKey, n: Vec3f, position: Vec3f, eye: Vec3f): Vec3f {
	if (key.cubeReflection) {
		return reflect(-normalize(eye - position), n);
	}
	return n;
}
