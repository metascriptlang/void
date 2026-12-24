import { Vec2f, Vec3f, Vec4f } from "../../shader/std";

export struct SurfaceUv {
	uv: Vec2f;
}

export struct VertexUv {
	uv: Vec2f;
}

export struct SampleUv {
	baseUv: Vec2f;
	nextUv: Vec2f;
	blend: float32;
}

export struct SurfaceTexel {
	texel: Vec4f;
	surfaceUv: Vec2f;
	noise: float32;
}

export struct LitShaded {
	color: Vec4f;
	uv: Vec2f;
	noise: float32;
}

export struct LitFaded {
	color: Vec4f;
	worldPosition: Vec3f;
}

// The hook site an app segment moves a vertex at (appMaterial.ms): Godot's vertex(), in world
// space after skinning or instancing and before projection. `local` is the model-space position,
// read only.
export struct VertexWorld {
	local: Vec3f;
	position: Vec3f;
	normal: Vec3f;
}

// The hook site an app segment shapes a surface at (appMaterial.ms), Godot's fragment(), once
// per fragment before any light: `albedo` is the linear surface colour every light is multiplied
// by, `alpha` its coverage, and `emission` is linear light added after the lights, not times the
// albedo (scene_forward_clustered.glsl:3183 @cafc17a). Each field the segment returns is the one
// the lights read, `normal` also the one written to the normal target.
export struct SurfaceIncoming {
	normal: Vec3f;
	position: Vec3f;
	albedo: Vec3f;
	alpha: float32;
	emission: Vec3f;
}

// The hook site an app segment lights a surface at (appMaterial.ms), Godot's light(), once for the
// sun and once per light record: `direction` points toward the light, `color` is linear and
// carries the light's power, `attenuation` is the shadow factor, `albedo` is the linear surface
// colour the sum is multiplied by, and `diffuse` is Void's term, which a segment replaces. A
// record gives its raw `lightPosition` and `range` (0 for the sun), so a segment applies its own
// falloff; a spot's cone and a cookie are in Void's `diffuse` only.
export struct LightIncoming {
	normal: Vec3f;
	position: Vec3f;
	albedo: Vec3f;
	direction: Vec3f;
	color: Vec3f;
	attenuation: float32;
	lightPosition: Vec3f;
	range: float32;
	diffuse: Vec3f;
}

// The same site on a pbr surface, once for the sun, each other directional light and each light
// record: `radiance` is the light's linear colour with its power, cone, cookie and falloff,
// `attenuation` the shadow factor, `view` and `direction` point to the eye and the light, and
// `light` is Void's term, diffuse and specular with the albedo in, which a segment replaces whole.
export struct PbrLightIncoming {
	normal: Vec3f;
	position: Vec3f;
	albedo: Vec3f;
	metalness: float32;
	roughness: float32;
	view: Vec3f;
	direction: Vec3f;
	radiance: Vec3f;
	attenuation: float32;
	light: Vec3f;
}

// The ambient term before any light is added, linear, per surface point: a segment replaces
// `light` (a hemisphere from the normal, as Godot's fragment() adds to EMISSION). On a pbr surface
// it is the light that reaches the surface, and under an environment it is not asked.
export struct AmbientIncoming {
	normal: Vec3f;
	position: Vec3f;
	albedo: Vec3f;
	light: Vec3f;
}
