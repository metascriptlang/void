// Uniform block slots and sizes in floats, from the `@binding` blocks in shader3d.ms.
export const SKIN_UNIFORM_SLOT: int32 = 7;
export const SKIN_UNIFORM_LENGTH: int32 = 768;
export const VERTEX_UNIFORM_SLOT: int32 = 0;
export const VERTEX_UNIFORM_LENGTH: int32 = 28;
export const LIGHT_UNIFORM_SLOT: int32 = 1;
// Laid out as shader3d.ms LightParams: ambient, dirLight, dirColor, then the clusters, then the
// cookie spot. LIGHT_COOKIE names the cookie spot as record + 1 (0 none), followed by its texture's
// id (store, index, generation), and the renderer writes LIGHT_COOKIE_MATRIX.
export const LIGHT_CLUSTER_GRID: int32 = 12;
export const LIGHT_CLUSTER_FACTORS: int32 = 16;
export const LIGHT_CLUSTER_VIEW: int32 = 20;
export const LIGHT_CLUSTER_SCREEN: int32 = 24;
export const LIGHT_COOKIE: int32 = 28;
export const LIGHT_COOKIE_MATRIX: int32 = 32;
// The directional lights after the sun (scene.ms collectLightsFor): their count, then up to
// LIGHT_FILL_MAX directions toward the light with power, then their colours.
export const LIGHT_DIR_COUNT: int32 = 48;
export const LIGHT_FILL_LIGHTS: int32 = 52;
export const LIGHT_FILL_COLORS: int32 = 80;
export const LIGHT_FILL_MAX: int32 = 7;
// The records that cast a shadow, named as the cookie spot is: float k names the caster of the
// spot map's layer k, or of the cube map's six layers from 6k.
export const LIGHT_SPOT_CASTERS: int32 = 108;
export const LIGHT_CUBE_CASTERS: int32 = 112;
// Heaps' forward buffer shadows two spots, and two points, a capsule and a rectangle
// (LightBuffer.hx:14-18).
export const SHADOW_CASTERS_MAX: int32 = 4;
export const LIGHT_UNIFORM_LENGTH: int32 = 116;
// A positioned light's record, following the block in collectLights' span: position and power,
// colour and range, then shapeA..shapeD (kind in shapeA.w; a point light reads no shape).
export const LIGHT_RECORD_TEXELS: int32 = 6;
export const LIGHT_RECORD_LENGTH: int32 = LIGHT_RECORD_TEXELS * 4;
export const LIGHT_RECORD_COLOR: int32 = 4;
export const LIGHT_RECORD_SHAPE: int32 = 8;
export const LIGHT_KIND_POINT: float32 = 0.0;
export const LIGHT_KIND_SPOT: float32 = 1.0;
export const LIGHT_KIND_RECTANGLE: float32 = 2.0;
export const LIGHT_KIND_CAPSULE: float32 = 3.0;
// The scene's shadow block (binding=5), laid out as shader3d.ms ShadowParams: the sun's cascades,
// then the shadowing spot's part, then the cube's. A part nobody wrote is zero and shades nothing.
export const SHADOW_UNIFORM_SLOT: int32 = 5;
export const SHADOW_CASCADE_FAR: int32 = 64;
export const SHADOW_CASCADE_INFO: int32 = 68;
export const SHADOW_CASCADE_VIEW: int32 = 72;
// Each part's PCF scale in texels (h3d.pass.Shadows pcfScale), 0 for one compared texel.
export const SHADOW_CASCADE_FILTER: int32 = 76;
export const SHADOW_CASCADE_NORMAL_BIAS: int32 = SHADOW_CASCADE_FILTER + 1;
// The spot map's part: a clip-to-map matrix a caster, then each caster's normal bias and position,
// then the map's bias, opacity, size and filter.
export const SHADOW_SPOT_BASE: int32 = 80;
export const SHADOW_SPOT_RECEIVERS: int32 = SHADOW_SPOT_BASE + SHADOW_CASTERS_MAX * 16;
export const SHADOW_SPOT_BIAS: int32 = SHADOW_SPOT_RECEIVERS + SHADOW_CASTERS_MAX * 4;
export const SHADOW_SPOT_OPACITY: int32 = SHADOW_SPOT_BIAS + 1;
export const SHADOW_SPOT_FILTER: int32 = SHADOW_SPOT_BIAS + 3;
// The cube map's part: each caster's position and near plane, then its far plane and normal bias,
// then the map's bias, opacity, size and filter.
export const SHADOW_CUBE_FACES: int32 = 6;
export const SHADOW_CUBE_BASE: int32 = SHADOW_SPOT_BIAS + 4;
export const SHADOW_CUBE_RANGES: int32 = SHADOW_CUBE_BASE + SHADOW_CASTERS_MAX * 4;
export const SHADOW_CUBE_BIAS: int32 = SHADOW_CUBE_RANGES + SHADOW_CASTERS_MAX * 4;
export const SHADOW_CUBE_OPACITY: int32 = SHADOW_CUBE_BIAS + 1;
export const SHADOW_CUBE_FILTER: int32 = SHADOW_CUBE_BIAS + 3;
export const SHADOW_UNIFORM_LENGTH: int32 = SHADOW_CUBE_BIAS + 4;
// The shadow maps' view and sampler slots (dirShadow's `binding=`), past a material's: the sun's
// map, then the spot's, then the cube's, which reads with the spot's sampler.
export const SHADOW_VIEW_SLOT: int32 = 4;
export const SHADOW_SAMPLER_SLOT: int32 = 2;
export const SPOT_SHADOW_VIEW_SLOT: int32 = 6;
export const SPOT_SHADOW_SAMPLER_SLOT: int32 = 3;
export const CUBE_SHADOW_VIEW_SLOT: int32 = 12;
// The slots a shadowed program reads the scene's maps at, which no material binds.
export const SHADOW_SCENE_VIEWS: uint32 =
	(1 << (SHADOW_VIEW_SLOT as uint32)) | (1 << (SPOT_SHADOW_VIEW_SLOT as uint32)) |
	(1 << (CUBE_SHADOW_VIEW_SLOT as uint32));
export const SHADOW_SCENE_SAMPLERS: uint32 =
	(1 << (SHADOW_SAMPLER_SLOT as uint32)) | (1 << (SPOT_SHADOW_SAMPLER_SLOT as uint32));
// The environment's cubes (shader3d.ms pbrEnvironmentLight), which a pbr program reads and the
// scene binds: an environment's, or a black cube when none is attached.
export const ENV_DIFFUSE_VIEW_SLOT: int32 = 7;
export const ENV_SPECULAR_VIEW_SLOT: int32 = 8;
export const ENV_SAMPLER_SLOT: int32 = 4;
export const ENV_SCENE_VIEWS: uint32 =
	(1 << (ENV_DIFFUSE_VIEW_SLOT as uint32)) | (1 << (ENV_SPECULAR_VIEW_SLOT as uint32));
export const ENV_SCENE_SAMPLERS: uint32 = 1 << (ENV_SAMPLER_SLOT as uint32);
export const LIGHT_RECORDS_VIEW_SLOT: int32 = 9;
export const CLUSTER_RECORDS_VIEW_SLOT: int32 = 10;
export const CLUSTER_INDICES_VIEW_SLOT: int32 = 11;
export const CLUSTER_SAMPLER_SLOT: int32 = 5;
// The cookie spot's texture (shader3d.ms cookieAt), read wherever the clustered lights are: the
// light's own, or a clear texel when no spot has one.
export const COOKIE_VIEW_SLOT: int32 = 13;
export const COOKIE_SAMPLER_SLOT: int32 = 6;
// The frame's ambient occlusion (ambientOcclusion.ms), read by every lit program while
// FRAME_OCCLUDED is 1: a white texel where the frame has none.
export const AMBIENT_OCCLUSION_VIEW_SLOT: int32 = 16;
export const CLUSTER_SCENE_VIEWS: uint32 = (1 << (LIGHT_RECORDS_VIEW_SLOT as uint32)) |
	(1 << (CLUSTER_RECORDS_VIEW_SLOT as uint32)) | (1 << (CLUSTER_INDICES_VIEW_SLOT as uint32)) |
	(1 << (COOKIE_VIEW_SLOT as uint32)) | (1 << (AMBIENT_OCCLUSION_VIEW_SLOT as uint32));
export const CLUSTER_SCENE_SAMPLERS: uint32 =
	(1 << (CLUSTER_SAMPLER_SLOT as uint32)) | (1 << (COOKIE_SAMPLER_SLOT as uint32));
// The scene's depth as a texture (Heaps' `depthMap` global), bound only while the decals and the
// soft particles draw.
export const SCENE_DEPTH_VIEW_SLOT: int32 = 14;
export const SCENE_DEPTH_SAMPLER_SLOT: int32 = 7;

export const SCENE_DEPTH_SCENE_VIEWS: uint32 = 1 << (SCENE_DEPTH_VIEW_SLOT as uint32);
export const SCENE_DEPTH_SCENE_SAMPLERS: uint32 = 1 << (SCENE_DEPTH_SAMPLER_SLOT as uint32);

// The scene's frame block (binding=6, shader3d.ms FrameParams): Heaps' `global.time`
// in seconds at FRAME_TIME, read by a key with a UV transform or a flipbook, and at
// FRAME_EXPOSURE the linear multiplier every scene program's colour is exposed by (toneMap); at
// FRAME_LINEAR 1 when the pass draws into an HDR target, where every scene program writes its
// colour linear and unexposed; at FRAME_TONE_MODE the curve (renderer.ms ToneMode) the exposed
// colour goes through.
export const FRAME_UNIFORM_SLOT: int32 = 6;
export const FRAME_UNIFORM_LENGTH: int32 = 28;
export const FRAME_TIME: int32 = 0;
export const FRAME_EXPOSURE: int32 = 1;
export const FRAME_LINEAR: int32 = 2;
export const FRAME_TONE_MODE: int32 = 3;
// The camera's world position at FRAME_CAMERA_POSITION (xyz): the view vector of a pbr key, as
// Heaps' PropsDefinition `cameraPosition`; in its w, FRAME_OCCLUDED.
export const FRAME_CAMERA_POSITION: int32 = 4;
export const FRAME_OCCLUDED: int32 = 7;
// The attached environment (renderer.ms attachEnvironment), as Heaps' Renderer.hx:715-723 loads
// pbrIndirect: irrPower (the power squared), irrSpecularLevels, and the cosine and sine of its
// rotation; a power of 0 lights a pbr key by the flat ambient instead.
export const FRAME_ENV_POWER: int32 = 8;
export const FRAME_ENV_LEVELS: int32 = 9;
export const FRAME_ENV_COS: int32 = 10;
export const FRAME_ENV_SIN: int32 = 11;
// The distance fog (fog.ms writeFog): its linear colour and strength; what each directional light
// adds around itself, and the exponent of that glow; then its falloff's numbers with its
// FogFalloffKind from 1, 0 for no fog, in the last float; and an atmospheric fog's inscattering.
export const FRAME_FOG_COLOR: int32 = 12;
export const FRAME_FOG_GLOW: int32 = 16;
export const FRAME_FOG_RANGE: int32 = 20;
export const FRAME_FOG_INSCATTERING: int32 = 24;
