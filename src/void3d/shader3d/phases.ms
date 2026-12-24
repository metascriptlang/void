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

// The lit surface under the PBR path: the material's albedo (linear, saturated as the material
// says) under the same ambient, directional and point lights litShade reads, from the camera
// frame.cameraPosition names. The sun is shadowed, as Heaps' `shadow` scales every light of a
// pass; a positioned light's own is recordShadowAt's. `specular` is the
// material's specular tint and reflectance, its tint times the texel under Heaps' SpecularTexture
// (h3d/shader/SpecularTexture.hx:11), as Bevy carries one specular_tint (pbr_fragment.wgsl:300-325).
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

// The lit surface: its colour (the vertex colour, times the texel when textured) under the
// ambient, directional and point lights, saturated as the material says.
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

// The ambient term before any light is added, linear, per surface point: a segment replaces
// `light` (a hemisphere from the normal, as Godot's fragment() adds to EMISSION).
export struct AmbientIncoming {
	normal: Vec3f;
	position: Vec3f;
	albedo: Vec3f;
	light: Vec3f;
}
