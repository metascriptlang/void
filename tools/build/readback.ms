// The void3d programs of tests/integration, and the rows each is judged by (tools/build/runs.ms).
import { BuildNode, LazyPath, host } from "std/build";
import { Check, MEMORY, Run, Screen, judgeAnswers, judged, passes, refused } from "./runs";

const hostOs = host().os;

function bothPresets(name: string, more: string[] = []): string[][] {
	return ["0", "1"].map((preset: string): string[] => [`${name}=${preset}`, ...more]);
}

// The scene drawn again with its depth turned (tests/harness/reverseDepth.ms).
const REVERSE_DEPTH: string[] = ["VOID_REVERSE_DEPTH=1"];

const PIXEL_ART_FEATURES = [
	"did not map the quad",
	"did not move with the time",
	"not its mirrored back texture",
	"the dissolved half drew",
	"not its edge colour",
	"the lit dissolved half drew",
	"not one frame over the quad",
	"not a quarter of the way",
	"the faded quad drew",
	"the keyed texel drew",
	"the sine wave did not move u",
];

const MAP_FEATURES = [
	"did not emit its emissive map",
	"the half strength emitted",
	"did not tilt toward \\+x",
	"did not tilt toward \\+y",
	"did not turn its tangent",
	"turned its bitangent",
];

const CARD_TABLE_FEATURES = [
	"the swapped render orders did not put",
	"the shadow is not darker",
	"the dissolved region does not show the board",
	"edge is not its edge colour",
	"the overlay is not composited",
	"only [0-9]* label pixels",
	"no flames above torch",
];

// The control hands a pipeline another's ticket, which only a backend that keeps what a ticket
// compiled can draw wrong.
function askedPipelines(): Run[] {
	const drawn: Run[] = passes("asked pipelines on");
	if (hostOs != "windows") { return drawn; }
	return [...drawn, refused(["the frame is ff0000, not green"], ["VOID_ASKED_CONTROL=1"])];
}

function meshLod(): Run[] {
	const runs: Run[] = [];
	const env = (control: string, index32: string, picked: string, outline: string): string[] => [
		`VOID_MESH_LOD_CONTROL=${control}`,
		`VOID_MESH_LOD_INDEX32=${index32}`,
		`VOID_MESH_LOD_SCENE=${picked}`,
		`VOID_MESH_LOD_OUTLINE=${outline}`,
	];
	for (const index32 of ["0", "1"]) {
		for (const outline of ["0", "1"]) {
			for (const picked of ["0", "1"]) {
				runs.push({ env: env("0", index32, picked, outline), says: ["^PASS mesh LOD:"] });
			}
			const controls =
				index32 == "1" ? ["6", "7"] : outline == "0" ? ["1", "2", "3", "4", "5", "8"] : [];
			for (const control of controls) {
				runs.push(
					refused(
						[
							"^FAIL mesh LOD: stage .* (silhouette did not match|material was replaced)",
						],
						env(control, index32, control == "8" ? "1" : "0", outline),
						"1",
					),
				);
			}
		}
	}
	return runs;
}

function particleFade(): Run[] {
	const runs: Run[] = [];
	for (const hdr of ["0", "1"]) {
		for (const [preset, post] of [["0", "0"], ["1", "0"], ["1", "1"], ["1", "2"]]) {
			const env = [
				`VOID_PARTICLE_FADE_HDR=${hdr}`,
				`VOID_PARTICLE_FADE_PIXEL_ART=${preset}`,
				`VOID_PARTICLE_FADE_POST=${post}`,
			];
			runs.push({ env, says: ["^PASS particle fade:"] });
			runs.push(
				refused(
					["alpha did not blend continuously"],
					[...env, "VOID_PARTICLE_FADE_CONTROL=1"],
				),
			);
		}
	}
	return runs;
}

// The case numbers are the ordinals of `Case` in tests/integration/dirShadow.ms.
function dirShadow(): Run[] {
	const runs: Run[] = [];
	const env = (preset: string, shadowCase: string, more: string[] = []): string[] => [
		`VOID_DIR_SHADOW_PIXEL_ART=${preset}`,
		`VOID_DIR_SHADOW_CASE=${shadowCase}`,
		...more,
	];
	const casts = (preset: string, shadowCase: string, more: string[] = []): void => {
		runs.push({ env: env(preset, shadowCase, more), says: ["^PASS dir shadow: "] });
	};
	const detached = (preset: string, more: string[] = []): void => {
		runs.push(refused(["no shadow under the caster"], env(preset, "1", more)));
	};
	for (const preset of ["0", "1"]) {
		for (const shadowCase of ["0", "2", "3", "4", "5", "6", "8", "9", "14", "15", "16", "17", "18", "19", "20", "21"]) {
			casts(preset, shadowCase);
		}
		for (const skinned of ["14", "15"]) {
			for (const control of ["1", "2"]) {
				runs.push(
					refused(
						["^FAIL dir shadow: .*no skinned shadow at actor"],
						env(preset, skinned, [`VOID_DIR_SHADOW_SKIN_CONTROL=${control}`]),
						"1",
					),
				);
			}
		}
		detached(preset);
		runs.push(refused(["dissolved half still cast"], env(preset, "7")));
		for (const shadowCase of ["0", "2", "3", "4", "5", "16", "17"]) {
			casts(preset, shadowCase, ["VOID_DIR_SHADOW_PCF5=1"]);
		}
		detached(preset, ["VOID_DIR_SHADOW_PCF5=1"]);
	}
	for (const shadowCase of ["0", "14", "15"]) {
		casts("0", shadowCase, ["VOID_DIR_SHADOW_PERSPECTIVE=1"]);
	}
	detached("0", ["VOID_DIR_SHADOW_PERSPECTIVE=1"]);
	// Keys programKeys.txt declares for no pixel-art row; 11 is 10's control.
	for (const shadowCase of ["10", "12", "13"]) {
		casts("0", shadowCase);
	}
	runs.push(refused(["dissolved half still cast"], env("0", "11")));
	return runs;
}

function targetTexture(): Run[] {
	const runs: Run[] = [];
	for (const preset of ["forward", "pixelArt"]) {
		const env = [`VOID_TARGET_TEXTURE_PRESET=${preset}`];
		runs.push({
			env,
			says: ["^PASS target texture: "],
			lines: 5,
			line: "^target texture: stage [0-9]* checked",
		});
		runs.push(
			refused(
				["^FAIL target texture: stage 1: lit: "],
				[...env, "VOID_TARGET_TEXTURE_STRAIGHT_CONTROL=1"],
			),
		);
		for (const [misuse, says] of [
			["closed", "a render target that was closed; release the materials"],
			["program", "premultiplied input needs a premultiplied program"],
			["feedback", "from the render target this pass draws into"],
		]) {
			runs.push(refused([says], [...env, `VOID_TARGET_TEXTURE_MISUSE=${misuse}`]));
		}
	}
	return runs;
}

function worldLabel(): Run[] {
	const runs: Run[] = [];
	for (const preset of ["forward", "pixelArt"]) {
		const env = [`VOID_WORLD_LABEL_PRESET=${preset}`];
		runs.push({
			env,
			says: ["^PASS world label: "],
			lines: 5,
			line: "^world label: stage [0-9]* checked",
		});
		runs.push(
			refused(
				["^FAIL world label: stage 0: a dark fringe"],
				[...env, "VOID_WORLD_LABEL_CONTROL=straight"],
			),
		);
		runs.push(
			refused(["^FAIL world label: stage 1: "], [...env, "VOID_WORLD_LABEL_CONTROL=facing"]),
		);
	}
	runs.push(refused(["build with -d:voidTextOutline"], ["VOID_WORLD_LABEL_OUTLINE=1"]));
	return runs;
}

function lightShadows(): Run[] {
	const envs: string[][] = [];
	// A spot, then the cube map's point, rectangle and capsule: `Case` in lightShadows.ms.
	for (const light of ["0", "1", "2", "3"]) {
		for (const [pcf, control, bias] of [
			["0", "0", "0"],
			["1", "0", "0"],
			["0", "1", "0"],
			["0", "0", "1"],
			["1", "0", "1"],
		]) {
			envs.push([
				`VOID_LIGHT_SHADOW_CASE=${light}`,
				`VOID_LIGHT_SHADOW_PCF=${pcf}`,
				`VOID_LIGHT_SHADOW_CONTROL=${control}`,
				`VOID_LIGHT_SHADOW_NORMAL_BIAS=${bias}`,
			]);
		}
		envs.push([`VOID_LIGHT_SHADOW_CASE=${light}`, "VOID_LIGHT_SHADOW_SECOND=1"]);
	}
	return passes("light shadow: ", envs);
}

function twoOrders(label: string, name: string): Run[] {
	return [
		...passes(`${label}: `, bothPresets(`${name}_PIXEL_ART`)),
		...bothPresets(`${name}_PIXEL_ART`, [`${name}_CONTROL=1`]).map(
			(env: string[]): Run => refused(["did not draw first", "did not draw last"], env),
		),
	];
}

function staticShadow(): Run[] {
	const stays = ["did not stay at the caster", "shadowed its new place before invalidateStatic"];
	return [
		...passes("static shadow: ", [
			["VOID_STATIC_SHADOW_MIXED=0"],
			["VOID_STATIC_SHADOW_MIXED=1"],
			["VOID_STATIC_SHADOW_MIXED=1", "VOID_STATIC_SHADOW_LAMP=1"],
			["VOID_STATIC_SHADOW_MIXED=0", "VOID_STATIC_SHADOW_LAMP=2"],
			["VOID_STATIC_SHADOW_MIXED=1", "VOID_STATIC_SHADOW_LAMP=2"],
		]),
		refused(
			[...stays, "a dynamic caster shadowed a Static map"],
			["VOID_STATIC_SHADOW_MIXED=0", "VOID_STATIC_SHADOW_CONTROL=1"],
			"1",
		),
		refused(stays, ["VOID_STATIC_SHADOW_MIXED=1", "VOID_STATIC_SHADOW_CONTROL=1"], "1"),
	];
}

function oneControl(label: string, says: string[], control: string): Run[] {
	return [...passes(`${label}: `), refused(says, [`${control}=1`], "1")];
}

const HELD_WITHOUT_RELEASE = [
	"meshSlots",
	"materialSlots",
	"liveMeshes",
	"liveMaterials",
	"uniformsUsed",
	"liveBuffers",
	"sceneNodes",
	"sceneSlots",
	"textureSlots",
	"liveTextures",
	"liveImages",
	"liveViews",
];

function levelChurn(): Run[] {
	const grew = HELD_WITHOUT_RELEASE.map(
		(name: string): string => `^FAIL level churn: ${name} grew by [1-9]`,
	);
	// Any other end is a scene that broke, not one that ran out.
	const ranOut =
		"^level churn: [0-9]+ frames, ended by (no refusal|MeshRefused|StreamRefused|TextureRefused)$";
	return [
		...passes("level churn: 310 levels"),
		refused([ranOut, ...grew], ["VOID_CHURN_CONTROL=1"], "1"),
	];
}

const CHECKS: Check[] = [
	{
		name: "targetTexture",
		runs: targetTexture(),
	},
	{ name: "mrtBlend", runs: passes("mrt blend: ") },
	{
		name: "alphaKill",
		runs: [
			...passes("alpha kill: ", bothPresets("VOID_ALPHA_KILL_PIXEL_ART")),
			{ env: ["VOID_ALPHA_KILL_SOLID=1"], says: [] },
			...bothPresets("VOID_ALPHA_KILL_PIXEL_ART", ["VOID_ALPHA_KILL_CONTROL=1"]).map(
				(env: string[]): Run => refused(["quarter-alpha texel drew"], env),
			),
		],
	},
	{
		name: "billboardBlend",
		runs: [
			...passes("billboard blend: ", bothPresets("VOID_BILLBOARD_BLEND_PIXEL_ART")),
			...bothPresets("VOID_BILLBOARD_BLEND_PIXEL_ART", [
				"VOID_BILLBOARD_BLEND_CONTROL=1",
			]).map((env: string[]): Run => refused(["did not blend over the backdrop"], env)),
		],
	},
	{
		name: "sortLayer",
		runs: twoOrders("sort layer", "VOID_SORT_LAYER"),
	},
	{
		name: "renderOrder",
		runs: twoOrders("render order", "VOID_RENDER_ORDER"),
	},
	{ name: "dirShadow", runs: dirShadow() },
	{
		name: "cascadeClamp",
		runs: [
			...passes("cascade clamp: ", [
				["VOID_CASCADE_CLAMP_MODE=0"],
				["VOID_CASCADE_CLAMP_MODE=1"],
			]),
			refused(["no shadow under the caster"], ["VOID_CASCADE_CLAMP_MODE=2"], "1"),
		],
	},
	{
		name: "movingMaterial",
		runs: [
			...passes("moving material: ", bothPresets("VOID_MOVING_PIXEL_ART")),
			...bothPresets("VOID_MOVING_PIXEL_ART", ["VOID_MOVING_CONTROL=1"]).map(
				(env: string[]): Run => refused(PIXEL_ART_FEATURES, env),
			),
		],
	},
	{
		name: "shadowFlags",
		runs: oneControl(
			"shadow flags",
			["the cast-off node still cast", "the receive-off node took"],
			"VOID_SHADOW_FLAGS_CONTROL",
		),
	},
	{ name: "staticShadow", runs: staticShadow() },
	{
		name: "materialStencil",
		runs: oneControl(
			"material stencil",
			["drew outside the writer's footprint"],
			"VOID_STENCIL_CONTROL",
		),
	},
	{
		name: "pbrSpecular",
		runs: oneControl(
			"pbr specular",
			[
				"the tinted specular drew",
				"not materialColorMatrixRaw plus the add",
				"drew the untransformed colour",
			],
			"VOID_PBR_CONTROL",
		),
	},
	{
		name: "pbrEffects",
		runs: oneControl(
			"pbr effects",
			[
				"flipbook: .* pixels differ",
				"keyed: .* pixels differ",
				"dissolved: .* pixels differ",
				"not its blue",
				"off the mix",
				"its two lights gave",
			],
			"VOID_PBR_EFFECTS_CONTROL",
		),
	},
	{
		name: "forwardSpecular",
		runs: oneControl(
			"forward specular",
			["is not the formula"],
			"VOID_FORWARD_SPECULAR_CONTROL",
		),
	},
	{
		name: "cubeReflection",
		runs: [
			...passes("cube reflection", bothPresets("VOID_CUBE_PIXEL_ART")),
			...bothPresets("VOID_CUBE_PIXEL_ART", ["VOID_CUBE_CONTROL=1"]).map(
				(env: string[]): Run =>
					refused(["along the normal it drew", "along the reflected view it drew"], env),
			),
		],
	},
	{
		name: "meshInstances",
		runs: oneControl(
			"mesh instances",
			["row 1 is still drawn where it was"],
			"VOID_MESH_INSTANCES_CONTROL",
		),
	},
	{
		name: "keptRows",
		runs: [
			...passes("kept rows:", [[], ["VOID_KEPT_ROWS_PBR=1"]]),
			refused(["pixels differ from the kept frame 0"], ["VOID_KEPT_ROWS_CONTROL=1"], "1"),
		],
	},
	{
		name: "skinJoints",
		runs: [
			...oneControl(
				"skin joints",
				["pixels differ from the rigid frame 0"],
				"VOID_SKIN_JOINTS_CONTROL",
			),
			refused(
				["frame 3: .* pixels differ from the rigid frame 0"],
				["VOID_SKIN_JOINTS_CONTROL=2"],
				"1",
			),
			refused(
				["frame 6: .* pixels differ from the painted frame 5"],
				["VOID_SKIN_JOINTS_CONTROL=3"],
				"1",
			),
		],
	},
	{
		name: "meshOutline",
		runs: [
			...passes("mesh outline: ", [[], REVERSE_DEPTH]),
			refused(["no outline ring above", "no outline ring below"], ["VOID_OUTLINE_CONTROL=1"], "1"),
		],
	},
	{
		name: "trailDraw",
		runs: oneControl(
			"trail draw",
			["did not cover its first stretch", "did not cover the stretch of its second write"],
			"VOID_TRAIL_CONTROL",
		),
	},
	{
		name: "mapMaterial",
		runs: [
			...passes("map material: ", bothPresets("VOID_MAP_PIXEL_ART")),
			...bothPresets("VOID_MAP_PIXEL_ART", ["VOID_MAP_CONTROL=1"]).map(
				(env: string[]): Run => refused(MAP_FEATURES, env),
			),
		],
	},
	{ name: "lightShadows", runs: lightShadows() },
	{
		name: "parallaxFrame",
		runs: passes("parallax", [["VOID_PARALLAX_CONTROL=0"], ["VOID_PARALLAX_CONTROL=1"]]),
	},
	{
		name: "spotCookie",
		runs: passes("spot cookie", [
			["VOID_SPOT_COOKIE_CONTROL=0"],
			["VOID_SPOT_COOKIE_CONTROL=1"],
		]),
	},
	{ name: "worldLabel", runs: worldLabel() },
	{
		name: "worldLabel",
		defines: ["voidTextOutline"],
		runs: passes("world label outline: ", [
			["VOID_WORLD_LABEL_OUTLINE=1", "VOID_WORLD_LABEL_PRESET=forward"],
			["VOID_WORLD_LABEL_OUTLINE=1", "VOID_WORLD_LABEL_PRESET=pixelArt"],
		]),
	},
	{
		name: "cardTable",
		runs: [
			...passes("card table: "),
			refused(CARD_TABLE_FEATURES, ["VOID_CARD_TABLE_CONTROL=1"]),
		],
	},
	{
		name: "exposure",
		runs: passes("exposure: ", bothPresets("VOID_EXPOSURE_PIXEL_ART")),
	},
	{ name: "environmentLight", runs: passes("environmentLight: ") },
	{ name: "gltfLoad", runs: passes("gltf load: ") },
	{
		name: "hdr",
		runs: passes("hdr: ", bothPresets("VOID_HDR_PIXEL_ART")),
	},
	{
		name: "bloom",
		runs: passes("bloom: ", bothPresets("VOID_BLOOM_PIXEL_ART")),
	},
	{ name: "decal", runs: passes("decal: ", [[], ["VOID_DECAL_STENCIL=1"], REVERSE_DEPTH]) },
	{ name: "sao", runs: passes("sao: ", [[], ["VOID_SAO_OFF=1"], REVERSE_DEPTH]) },
	{ name: "fog", runs: passes("fog: ", [[], ["VOID_FOG_OFF=1"]]) },
	{
		name: "ssr",
		runs: [
			...passes("ssr: ", [[], REVERSE_DEPTH]),
			refused(["the floor does not show the wall where its mirror does"], ["VOID_SSR_OFF=1"], "1"),
		],
	},
	{ name: "reverseDepth", runs: passes("reverse depth: ") },
	{ name: "occlusion", runs: passes("occlusion: ") },
	{
		name: "outlinePbr",
		runs: [
			...passes("outline over pbr: ", [[], ["VOID_OUTLINE_PBR_HDR=1"], REVERSE_DEPTH]),
			refused(["the lines are missing"], ["VOID_OUTLINE_PBR_OFF=1"], "1"),
		],
	},
	{ name: "screenColour", runs: passes("screen colour: ") },
	{
		name: "forwardOutline",
		runs: passes("forward outline: ", [
			[], ["VOID_OUTLINE_FRAMEBUFFER_FACTOR=2"], ["VOID_OUTLINE_STENCIL=1"], REVERSE_DEPTH,
		]),
	},
	{ name: "physicalMaterials", runs: passes("physical materials: ") },
	{ name: "specularTexture", runs: passes("specular texture: ") },
	{
		name: "screenDepth",
		runs: [
			...passes("screen depth: ", [[], REVERSE_DEPTH]),
			refused(["the wall did not cut the label behind it"], ["VOID_SCREEN_DEPTH_OFF=1"], "1"),
		],
	},
	{ name: "graphicsLine", runs: passes("graphicsLine: ", [[], REVERSE_DEPTH]) },
	{ name: "particleFade", runs: particleFade() },
	{ name: "particleGpuTarget", runs: passes("particle gpu target:") },
	{
		name: "particleScene",
		runs: [
			...passes("particle scene:", [[], REVERSE_DEPTH]),
			refused(["the puffs between the targets differ"], ["VOID_PARTICLE_SCENE_CONTROL=1"]),
			refused(["fell through the floor"], ["VOID_PARTICLE_SCENE_CONTROL=2"]),
			refused(["the GPU's torch and its picture differ"], ["VOID_PARTICLE_SCENE_CONTROL=3"]),
		],
	},
	{
		name: "softParticle",
		runs: passes("soft particle:", [["VOID_SOFT_STENCIL=0"], ["VOID_SOFT_STENCIL=1"], REVERSE_DEPTH]),
	},
	{
		name: "particleMesh",
		runs: bothPresets("VOID_PARTICLE_MESH_PIXEL_ART").flatMap((env: string[]): Run[] => [
			{ env, says: [], lines: 2, line: "^PASS particle mesh:" },
			refused(
				["stage=0: the blue particle is not blue"],
				[...env, "VOID_PARTICLE_MESH_CONTROL=1"],
			),
		]),
	},
	{
		name: "anisotropy",
		runs: [...passes("anisotropy:"), refused(["blurred together"], ["VOID_ANISOTROPY=1"])],
	},
	{
		name: "fxaaForward",
		runs: [
			...passes("forward FXAA:", ["0", "1", "2"].map((kind: string): string[] => [`VOID_FXAA_CASE=${kind}`])),
			refused(["are between black and white"], ["VOID_FXAA_CONTROL=1"]),
			refused(["it does not draw the first frame"], ["VOID_FXAA_CONTROL=2"]),
		],
	},
	{
		name: "appEffects",
		runs: [
			...passes("app effects:", [["VOID_EFFECTS_HDR=0"], ["VOID_EFFECTS_HDR=1"]]),
			refused(["the object is red, not green"], ["VOID_EFFECTS_CONTROL=1"]),
			refused(["the object is cyan, not blue"], ["VOID_EFFECTS_CONTROL=2"]),
		],
	},
	{ name: "meshLod", runs: meshLod() },
	{
		name: "gltfLevels",
		runs: [
			...passes("gltf levels:"),
			refused(["stage 0: the halves are red and yellow"], ["VOID_GLTF_LEVELS_CONTROL=1"]),
			refused(["stage 3: the halves are nothing and blue"], ["VOID_GLTF_LEVELS_CONTROL=2"]),
		],
	},
	{
		name: "generatedLevels",
		runs: [
			...passes("generated levels:"),
			refused(["stage 2: .* pixels differ from the full ring"], ["VOID_GENERATED_LEVELS_CONTROL=1"]),
			refused(["stage 1: the level drawn is white, not red"], ["VOID_GENERATED_LEVELS_CONTROL=2"]),
		],
	},
	{ name: "askedPipelines", runs: askedPipelines() },
	{ name: "storeIdentity", release: true, runs: passes("store identity:") },
	{ name: "viewTeardown", release: true, runs: passes("view teardown:") },
	{
		name: "campfirePick",
		runs: [{ says: [], lines: 3, line: "^PASS campfire pick:" }],
	},
	{
		name: "campfireSteady",
		release: true,
		runs: [
			...passes("campfire steady:"),
			refused(["^FAIL campfire steady: pipelines went from"], ["VOID_STEADY_CONTROL=1"], "1"),
		],
	},
	{ name: "levelChurn", runs: levelChurn() },
	{
		name: "textureBudget",
		runs: oneControl(
			"texture budget",
			["shows level 0, not the ones it kept"],
			"VOID_TEXTURE_BUDGET_CONTROL",
		),
	},
	{ name: "appMaterialTextures", runs: passes("appMaterial textures:") },
	{ name: "blockFrame", runs: passes("compressed blocks:") },
	{ name: "copyAlpha", runs: passes("copy alpha:") },
	{ name: "drawFrameStats", runs: passes("draw frame stats:") },
	{ name: "gltfBlocks", runs: passes("gltf blocks:") },
	{ name: "gltfColour", runs: passes("gltf colour:") },
	{
		name: "materialLodBias",
		runs: [
			...passes("lod bias", [
				["VOID_LOD_BIAS=0"],
				["VOID_LOD_BIAS=2"],
				["VOID_LOD_BIAS=2", "VOID_LOD_LIT=1"],
			]),
			refused(["the centre drew .*, not level 2"], ["VOID_LOD_BIAS=0", "VOID_LOD_EXPECT=2"]),
		],
	},
	{ name: "mipFrame", runs: [...passes("mip frame:"), refused(["^FAIL mip frame: stage"], ["VOID_MIP_OFF=1"])] },
	{
		name: "particleVisual",
		runs: bothPresets("VOID_PARTICLE_VISUAL_PIXEL_ART").flatMap((env: string[]): Run[] => [
			...passes("particle visual:", [env]),
			...["1", "2", "3"].map(
				(control: string): Run =>
					refused(["^FAIL particle visual:"], [...env, `VOID_PARTICLE_VISUAL_CONTROL=${control}`]),
			),
		]),
	},
	{ name: "pbrCrowdedKey", runs: passes("crowded key") },
	{ name: "runUniformGuard", runs: passes("run uniform guard") },
	{
		name: "skyScreen",
		runs: [
			...passes("skyScreen:", [[], REVERSE_DEPTH]),
			refused(["^FAIL skyScreen: stage"], ["VOID_SKY_SCREEN_UNSCALED=1"]),
			refused(["recompose refused the kept frame"], ["VOID_SKY_SCREEN_MARK=1"]),
		],
	},
];

// Each host reads its own backend back: Metal, D3D12, and GL core on Linux, where the build hosts
// have no display and a run draws into Xvfb's.
export function readbackChecks(inputs: LazyPath[], screen: Screen): BuildNode[] {
	return [
		judgeAnswers(),
		...CHECKS.flatMap((check: Check): BuildNode[] => judged(check, inputs, screen)),
	];
}

// The same programs drawn into memory by a CPU build, which has no compute, no block-compressed
// texture and no depth buffer of a window.
const GPU_ONLY: string[] = [
	"blockFrame",
	"gltfBlocks",
	"occlusion",
	"particleGpuTarget",
	"particleScene",
	"screenDepth",
	"textureBudget",
];

const CPU_ONLY: Check[] = [{ name: "cpuPrograms", runs: passes("CPU programs:") }];

export function readbackCpuChecks(inputs: LazyPath[]): BuildNode[] {
	const shared = CHECKS.filter((check: Check): boolean => !GPU_ONLY.includes(check.name));
	return [
		judgeAnswers(),
		...CPU_ONLY.concat(shared).flatMap(
			(check: Check): BuildNode[] => judged(check, inputs, MEMORY),
		),
	];
}
