// Programs that draw, read their pixels back and judge them (tests/integration). Each is built once
// and run once for every row; a control row draws the scene without the feature and must be refused
// by the line that names what is missing, so a check that can no longer fail is itself a failure.
import {
	Arg,
	BuildNode,
	Command,
	Executable,
	LazyPath,
	Optimize,
	addArgs,
	addArtifactArg,
	addPrefixedOutputDirectoryArg,
	executable,
	path,
	systemCommand,
} from "std/build";
import { define } from "std/meta";

const hostOs: string = @comptime { return define("os"); };

export interface Run {
	env?: string[];
	says: string[];
	// "0", "1", or "!0" for any refusal.
	exit?: string;
	// Why a run that is no control must be refused.
	unbuilt?: string;
	lines?: number;
	line?: string;
}

// Where a run draws: into Xvfb's display on Linux, and after the session check on Windows.
export interface Screen {
	xvfb: string;
	needs: BuildNode[];
}

interface Check {
	name: string;
	defines?: string[];
	release?: boolean;
	runs: Run[];
}

const JUDGE =
	'want=$1 count=$2 counted=$3 program=$4; shift 4; run=("$program"); ' +
	'[ -z "$VOID_XVFB" ] || run=("$VOID_XVFB" -a -s "-screen 0 1280x1024x24" "$program"); ' +
	'out=$("${run[@]}" 2>&1); code=$?; ' +
	"out=${out//$'\\r'/}; printf '%s\\n' \"$out\"; " +
	'if [ "$want" = "!0" ]; then [ $code -ne 0 ]; else [ $code -eq "$want" ]; fi || ' +
	'{ echo "exit $code, expected $want"; exit 1; }; ' +
	'for line in "$@"; do grep -qE -- "$line" <<< "$out" || { echo "no line matches: $line"; exit 1; }; done; ' +
	'[ "$count" = 0 ] || [ "$(grep -cE -- "$counted" <<< "$out")" = "$count" ] || ' +
	'{ echo "not $count lines match: $counted"; exit 1; }';

function passes(line: string, envs: string[][] = [[]]): Run[] {
	return envs.map((env: string[]): Run => ({ env, says: [`^PASS ${line}`] }));
}

export function refused(says: string[], env: string[], exit: string = "!0"): Run {
	return { env, says, exit };
}

function bothPresets(name: string, more: string[] = []): string[][] {
	return ["0", "1"].map((preset: string): string[] => [`${name}=${preset}`, ...more]);
}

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
		for (const shadowCase of ["0", "2", "3", "4", "5", "6", "8", "9", "14", "15", "16", "17"]) {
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
			if (hostOs == "windows") {
				runs.push({
					...refused(
						["GPUShaderBinding.sampleType 'depth' is not ported to d3d12 yet"],
						env(preset, shadowCase, ["VOID_DIR_SHADOW_PCF5=1"]),
					),
					unbuilt: "soft shadows are not ported to D3D12, must stop by name",
				});
			} else {
				casts(preset, shadowCase, ["VOID_DIR_SHADOW_PCF5=1"]);
			}
		}
		// It draws without the map, so where Pcf5 stops it would only repeat the control above.
		if (hostOs != "windows") {
			detached(preset, ["VOID_DIR_SHADOW_PCF5=1"]);
		}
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
		],
	},
	{
		name: "meshOutline",
		runs: oneControl(
			"mesh outline",
			["no outline ring above", "no outline ring below"],
			"VOID_OUTLINE_CONTROL",
		),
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
	{
		name: "hdr",
		runs: passes("hdr: ", bothPresets("VOID_HDR_PIXEL_ART")),
	},
	{
		name: "bloom",
		runs: passes("bloom: ", bothPresets("VOID_BLOOM_PIXEL_ART")),
	},
	{ name: "decal", runs: passes("decal: ", [[], ["VOID_DECAL_STENCIL=1"]]) },
	{ name: "sao", runs: passes("sao: ") },
	{ name: "screenColour", runs: passes("screen colour: ") },
	{ name: "graphicsLine", runs: passes("graphicsLine: ") },
	{ name: "particleFade", runs: particleFade() },
	{ name: "particleGpuTarget", runs: passes("particle gpu target:") },
	{
		name: "particleScene",
		runs: [
			...passes("particle scene:"),
			refused(["the puffs between the targets differ"], ["VOID_PARTICLE_SCENE_CONTROL=1"]),
			refused(["fell through the floor"], ["VOID_PARTICLE_SCENE_CONTROL=2"]),
			refused(["the GPU's torch and its picture differ"], ["VOID_PARTICLE_SCENE_CONTROL=3"]),
		],
	},
	{
		name: "softParticle",
		runs: passes("soft particle:", [["VOID_SOFT_STENCIL=0"], ["VOID_SOFT_STENCIL=1"]]),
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
	{ name: "meshLod", runs: meshLod() },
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
];

// A swapchain needs a display, and ssh on Windows runs in session 0, which has none.
const ON_THE_CONSOLE =
	"session=$(powershell -NoProfile -Command '(Get-Process -Id $PID).SessionId' | tr -d '\\r'); " +
	"case $session in [1-9]*) exit 0 ;; esac; " +
	'echo "a D3D12 run needs the console session, and this is session $session (ssh is 0). Build here, then from the ' +
	"same folder: desk.sh run --cwd <folder> -- bash -lc 'msc build readback' (~/metascript/.gate-host/README.md)\"; exit 1";

export function windowsConsole(): BuildNode {
	const check = systemCommand(["bash", "-c", ON_THE_CONSOLE], {
		expectExitCode: 0,
		description: "this session has a display to draw into",
	});
	check.hasSideEffects = true;
	return check;
}

function judgeCommand(
	run: Run,
	inputs: LazyPath[],
	screen: Screen,
	what: string,
	script: string,
): Command {
	const env: Record<string, Arg> = { VOID_QUIET_WINDOW: "1", VOID_XVFB: screen.xvfb };
	for (const pair of run.env ?? []) {
		const at = pair.indexOf("=");
		env[pair.slice(0, at)] = pair.slice(at + 1);
	}
	const control = (run.exit ?? "0") == "0" ? "" : `, ${run.unbuilt ?? "must be refused"}`;
	const command = systemCommand(["bash", "-c", script, "readback"], {
		env,
		inputs,
		expectExitCode: 0,
		description: [what, ...(run.env ?? [])].join(" ") + control,
	});
	for (const node of screen.needs) {
		command.deps.push(node);
	}
	return command;
}

function addExpectations(command: Command, program: Executable, run: Run): void {
	command.addArgs([run.exit ?? "0", String(run.lines ?? 0), run.line ?? ""]);
	command.addArtifactArg(program);
	command.addArgs(run.says);
}

const INTO_FRAMES = 'frames=$1; shift; mkdir -p "$frames"; export CAPTURE_PREFIX="$frames/frame"; ';

// The directory the run's captures land in.
export function captured(
	program: Executable,
	run: Run,
	inputs: LazyPath[],
	screen: Screen,
	what: string,
): LazyPath {
	const command = judgeCommand(run, inputs, screen, what, INTO_FRAMES + JUDGE);
	const frames = command.addPrefixedOutputDirectoryArg("", "frames");
	addExpectations(command, program, run);
	return frames;
}

function judged(check: Check, inputs: LazyPath[], screen: Screen): BuildNode[] {
	const program = executable({
		entry: path(`../../tests/integration/${check.name}.ms`),
		defines: check.defines ?? [],
		optimize: (check.release ?? false) ? Optimize.ReleaseSafe : Optimize.Debug,
	});
	return check.runs.map((run: Run): BuildNode => {
		const command = judgeCommand(run, inputs, screen, check.name, JUDGE);
		addExpectations(command, program, run);
		return command;
	});
}

// answers <accepts|refuses> <exit> <printed> <wanted exit> <count> <counted> <line>
const FAKE_RUNS =
	'judge=$1 fake=$2/fake; mkdir -p "$2"; bad=0; ' +
	'printf \'#!/bin/bash\\nprintf "%%b\\\\n" "$SAYS"; exit "$ENDS"\\n\' > "$fake"; chmod +x "$fake"; ' +
	'answers() { got=refuses; ! SAYS=$3 ENDS=$2 bash -c "$judge" judge "$4" "$5" "$6" "$fake" "$7" > /dev/null || got=accepts; ' +
	'[ $got = "$1" ] || { bad=1; echo "the judge $got exit $2 saying [$3], wanting exit $4, $5 of [$6], a line [$7]"; }; }; ' +
	"answers accepts 1 'FAIL quad' 1 0 '' '^FAIL quad'; " +
	"answers refuses 0 'FAIL quad' 1 0 '' '^FAIL quad'; " +
	"answers refuses 2 'FAIL quad' 1 0 '' '^FAIL quad'; " +
	"answers refuses 1 'FAIL load' 1 0 '' '^FAIL quad'; " +
	"answers accepts 3 'FAIL quad' '!0' 0 '' '^FAIL quad'; " +
	"answers refuses 0 'FAIL quad' '!0' 0 '' '^FAIL quad'; " +
	"answers accepts 0 'PASS a\\nPASS b' 0 2 '^PASS' ''; " +
	"answers refuses 0 'PASS a' 0 2 '^PASS' ''; " +
	"answers refuses 0 'PASS a\\nPASS b\\nPASS c' 0 2 '^PASS' ''; " +
	"exit $bad";

function judgeAnswers(): BuildNode {
	const command = systemCommand(["bash", "-c", FAKE_RUNS, "judge", JUDGE], {
		env: { VOID_XVFB: "" },
		expectExitCode: 0,
		description: "the judge refuses a wrong exit, another line and a wrong count",
	});
	const _dir = command.addPrefixedOutputDirectoryArg("", "judge");
	return command;
}

// Each host reads its own backend back: Metal, D3D12, and GL core on Linux, where the build hosts
// have no display and a run draws into Xvfb's.
export function readbackChecks(inputs: LazyPath[], screen: Screen): BuildNode[] {
	return [
		judgeAnswers(),
		...CHECKS.flatMap((check: Check): BuildNode[] => judged(check, inputs, screen)),
	];
}
