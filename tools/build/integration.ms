// The programs of tests/integration outside void3d's readback table: void2d, the door, host views
// and device loss, each with its named misuse runs (tools/build/runs.ms).
import { BuildNode, LazyPath } from "std/build";
import { Check, Run, Screen, judged, passes, refused } from "./runs";

const REMOVED_DEVICE: Run = {
	env: ["VOID_DEVICE_LOSS_REMOVED=1"],
	says: ["the device was removed for 0x887a0005; making it again", "^PASS device loss:"],
};

function misuses(variable: string, says: Record<string, string>): Run[] {
	const runs: Run[] = [];
	for (const [name, line] of says) {
		runs.push(refused([line], [`${variable}=${name}`]));
	}
	return runs;
}

// The foreign shader registers before and after the presets' own.
function registration(): Run[] {
	return ["1", "2"].flatMap((order: string): Run[] => {
		const env = [`VOID_GPU_REGISTRATION=${order}`];
		return [
			{ env, says: ["^PASS mixed frame:"] },
			refused(
				["^FAIL mixed frame: the foreign consumer overlaps or misses"],
				[...env, "VOID_GPU_REGISTRATION_ORDER_CONTROL=1"],
			),
		];
	});
}

function screenOver(): Run[] {
	const erased = (env: string[]): Run =>
		refused(["^FAIL screen over: pixel"], [...env, "VOID_SCREEN_OVER_REPLACE=1"], "1");
	return [
		{ env: ["VOID_SCREEN_OVER_HOLD=3"], says: [] },
		{ says: ["^screen over:"] },
		erased([]),
		...["0", "1"].flatMap((post: string): Run[] => {
			const env = ["VOID_SCREEN_OVER_PIXEL_ART=1", `VOID_PIXEL_ART_POST=${post}`];
			return [
				{ env, says: [] },
				erased(env),
				{
					env: [
						...env,
						"VOID_PIXEL_ART_ZERO_ALPHA=1",
						"VOID_PIXEL_ART_DEPTH_WRITE=0",
						"VOID_PIXEL_ART_LESS_EQUAL=1",
					],
					says: [],
				},
			];
		}),
	];
}

// The program names the backend it must be drawn by: sokol's numbers, kept by voidCaptureBackend.
function colourSampler(hostOs: string): Run[] {
	const backend = hostOs == "windows" ? "7" : hostOs == "macos" ? "5" : "4";
	const env = (dpi: string, mutant: string): string[] => [
		`COLOUR_SAMPLER_BACKEND=${backend}`,
		`COLOUR_SAMPLER_DPI=${dpi}`,
		`COLOUR_SAMPLER_MUTANT=${mutant}`,
	];
	const mutant = (number: string, reason: string): Run => ({
		env: env("1", number),
		says: [`^FAIL colourSampler: ${reason} `],
		never: "^PASS colourSampler ",
		exit: "1",
	});
	return [
		...passes("colourSampler backend ", [env("1", "0"), env("2", "0")]),
		mutant("1", "bilinear pixel"),
		mutant("2", "nearest reset pixel"),
	];
}

function twoViews(hostOs: string): Run[] {
	const runs = [
		...passes("two views"),
		refused(["fbWidth outside a view frame"], ["VOID_VIEWS_OUTSIDE=1"]),
	];
	if (hostOs == "macos") {
		runs.push({
			env: ["OBJC_DEBUG_MISSING_POOLS=YES"],
			says: ["^PASS two views"],
			never: "of class CAMetalDrawable autoreleased with no pool",
		});
	}
	return runs;
}

function unsmoothed(samples: string): Run {
	return {
		env: [`VOID_VIEW_SAMPLES=${samples}`],
		says: [`^FAIL view samples: only 0 edge pixels are partly covered with ${samples} samples$`],
		exit: "1",
		lines: 1,
		line: "^FAIL",
		unbuilt: "Mesa's software device smooths no window or pbuffer, for a plain C program either",
	};
}

function viewSamples(hostOs: string): Run[] {
	const onMesa: boolean = hostOs == "linux";
	return [
		...passes("view samples: ", [["VOID_VIEW_SAMPLES=1"], ["VOID_VIEW_SAMPLES=1", "VOID_VIEW_DEPTH=1"]]),
		...(onMesa ? [unsmoothed("4")] : passes("view samples: ", [["VOID_VIEW_SAMPLES=4"], ["VOID_VIEW_SAMPLES=4", "VOID_VIEW_DEPTH=1"]])),
		// Apple GPUs stop at 4 and Mesa's software device has no 2, each by name.
		{
			env: ["VOID_VIEW_SAMPLES=2"],
			says: ["^PASS view samples: |no EGLConfig with 2 samples"],
			exit: "any",
		},
		onMesa
			? unsmoothed("8")
			: {
					env: ["VOID_VIEW_SAMPLES=8"],
					says: ["^PASS view samples: |sampleCount '8' is not supported"],
					exit: "any",
				},
		refused(["after the first voidViewCreate"], ["VOID_VIEW_SAMPLES_LATE=1"]),
		refused(["takes 1, 2, 4 or 8 samples"], ["VOID_VIEW_SAMPLES=3"]),
	];
}

function checks(hostOs: string): Check[] {
	const list: Check[] = [
		{
			name: "mixedFrame",
			release: true,
			runs: [
				{ says: ["^mixed frame:"] },
				refused(["^FAIL mixed frame: .* inside the quad"], ["VOID_MIXED_3D_OVER_2D=1"]),
				refused(
					["prepareFrame on a frame no drawToScreen or endPrepared ended"],
					["VOID_MIXED_PREPARE_TWICE=1"],
				),
				refused(
					["drawToScreen in a later sokol frame"],
					["VOID_MIXED_SCREEN_NEXT_FRAME=1"],
				),
				...registration(),
			],
		},
		{ name: "doorBlendModes", release: true, runs: passes("door blend modes:") },
		{ name: "pipelineCacheOwner", release: true, runs: passes("pipeline cache owner:") },
		{ name: "retainedReplay", release: true, runs: passes("retained replay:") },
		{
			name: "drawContexts",
			release: true,
			runs: [
				...passes("draw contexts:"),
				refused(
					["cannot activate context.*prepared frame.*expired"],
					["VOID_DRAW_CONTEXT_EXPIRED=1"],
				),
			],
		},
		{
			name: "frameProfiler",
			release: true,
			defines: ["voidProfiler"],
			runs: passes("frame profiler:"),
		},
		{
			name: "preparedScenes",
			release: true,
			runs: [
				...passes("prepared scenes:"),
				...misuses("VOID_PREPARED_MISUSE", {
					"unprepared": "with no prepared frame",
					"twice": "again before drawScreen",
					"no-pass": "outside a screen pass",
					"nested": "with a pass already open",
					"consumed": "with no prepared frame",
					"expired": "prepared frame expired",
					"size": "drawScreen 120x60 does not match prepared",
				}),
			],
		},
		{ name: "screenOver", release: true, runs: screenOver() },
		{
			name: "layerSlot",
			release: true,
			runs: [
				{ env: ["VOID_LAYER_SLOT_HOLD=3"], says: [] },
				...passes("layer slot:"),
				refused(["^FAIL layer slot: pixel"], ["VOID_LAYER_SLOT_CONTROL=1"], "1"),
				...misuses("VOID_LAYER_SLOT_MISUSE", {
					"not-slot": "which is not a layer slot",
					"foreign": "of another scene",
					"hidden": "did not paint on the screen",
					"backwards": "paints before the part already drawn",
				}),
			],
		},
		{
			name: "nodeDepth",
			release: true,
			runs: [
				...passes("node depth:"),
				...(hostOs == "macos" ? [
					refused(["with a depth buffer, which setScreenDepth"], ["VOID_NODE_DEPTH_UNASKED=1"]),
				] : []),
			],
		},
		{
			name: "coveringBoxes",
			release: true,
			runs: [
				...passes("covering boxes:"),
				...(hostOs == "macos" ? [
					refused(["with a depth buffer, which setScreenDepth"], ["VOID_COVERS_UNASKED=1"]),
				] : []),
			],
		},
		{
			name: "paintedSlots",
			release: true,
			runs: [
				...passes("painted slots:"),
				refused(
					["paintedSlots with no prepared frame"],
					["VOID_PAINTED_SLOTS_MISUSE=unprepared"],
				),
			],
		},
		{
			name: "glyphClip",
			release: true,
			defines: ["voidSvg", "voidColourEmoji", "voidSdfText"],
			runs: ["1", "2", "3"].flatMap((dpi: string): Run[] =>
				passes(`glyph clip dpi ${dpi}:`, [[`GLYPH_DPI=${dpi}`]]),
			),
		},
		{ name: "pictureMask", release: true, runs: passes("pictureMask: ") },
		{ name: "bigGlyph", release: true, runs: passes("bigGlyph: ") },
		{
			name: "colourSampler",
			release: true,
			defines: ["voidColourEmoji"],
			runs: colourSampler(hostOs),
		},
		{
			name: "sceneTarget",
			release: true,
			runs: [
				...passes("scene target:"),
				...misuses("VOID_SCENE_TARGET_MISUSE", {
					"unprepared": "with no prepared frame",
					"consumed": "with no prepared frame",
					"size": "does not match prepared",
					"closed": "was closed",
					"empty": "allocated Rgba8",
					"generation": "of GPU context",
					"format": "allocated Rgba8",
					"open": "with a pass already open",
					"expired": "prepared frame expired",
					"dpi": "does not match prepared",
					"destroyed-view": "was released",
				}),
			],
		},
		{
			name: "targetOwner",
			release: true,
			runs: [
				...passes("target owner:"),
				...misuses("VOID_TARGET_OWNER_MISUSE", {
					"closed-empty": "gpu door: resize on a render target that was closed",
					"color": "gpu door: asColor on a render target that was closed",
					"depth": "gpu door: asDepth on a render target that was closed",
					"begin-closed": "gpu door: beginTarget on a render target that was closed",
					"refused-zero": "gpu door: resize refused a 0x8 Rgba8 target image",
					"refused-pool": "webgpu [a-z0-9]+: view pool exhausted",
				}),
			],
		},
		{ name: "targetPresetEpoch", release: true, runs: passes("target preset epoch:") },
		{
			name: "viewPaint",
			release: true,
			runs: [
				...passes("view paint:"),
				refused(
					["only a Group or a Rect can take a background"],
					["VOID_VIEW_PAINT_MISUSE=label"],
				),
			],
		},
		{
			name: "sceneLifetime",
			release: true,
			runs: [
				...passes("scene lifetime:"),
				...misuses("VOID_SCENE_LIFETIME_MISUSE", {
					"present": "closed scene",
					"node": "closed scene",
					"construct": "closed scene",
					"close": "closed scene",
				}),
			],
		},
		{
			name: "sceneOcclusion",
			release: true,
			runs: [
				...passes("scene occlusion:"),
				...misuses("VOID_SCENE_OCCLUSION_MISUSE", {
					"prepared": "between prepare and drawScreen",
					"closed": "releaseGpu on a closed scene",
				}),
			],
		},
		{
			name: "sceneOcclusion",
			release: true,
			defines: ["voidColourEmoji"],
			runs: passes("scene occlusion:"),
		},
		{
			name: "deviceLoss",
			release: true,
			defines: ["voidSvg"],
			runs: [
				...passes("device loss:"),
				...(hostOs == "windows" ? [REMOVED_DEVICE] : []),
				...misuses("VOID_DEVICE_LOSS_MISUSE", {
					"adopted": "adopted image died with it",
					"reupload": "its image is immutable",
				}),
			],
		},
		{
			name: "deviceLoss",
			release: true,
			defines: ["voidColourEmoji"],
			runs: passes("device loss:"),
		},
		{
			name: "deviceLoss3d",
			release: true,
			runs: passes("device loss 3d:", [
				["VOID_DEVICE_LOSS_PRESET=forward"],
				["VOID_DEVICE_LOSS_PRESET=pixelArt"],
				["VOID_DEVICE_LOSS_PRESET=outlined"],
			]),
		},
		{ name: "filterChain", release: true, runs: passes("filterChain") },
		{ name: "flatPicture", runs: passes("flat picture:") },
		{ name: "cpuWindow", defines: ["voidCpu"], release: true, runs: passes("CPU window:") },
		{ name: "screenRect", runs: passes("screen rect:", hostOs == "macos" ? [[]] : [[], ["VOID_SCREEN_RECT_SAMPLES=4"]]) },
		{ name: "filterReplay", release: true, runs: passes("filterReplay:") },
		{ name: "perspectiveScroll", release: true, runs: passes("perspectiveScroll") },
		{ name: "twoViews", runs: twoViews(hostOs) },
		{ name: "viewSamples", runs: viewSamples(hostOs) },
	];
	// Xvfb has no window manager, so nothing there clamps the window the trap waits for.
	if (hostOs == "linux") {
		list.push({ name: "linuxViews", alone: true, runs: passes("linux views") });
		list.push({
			name: "linuxViewsParentGone",
			alone: true,
			runs: passes("linux views parent gone:"),
		});
		list.push({ name: "vulkanDevice", alone: true, runs: passes("vulkan device:") });
		list.push({
			name: "vulkanSwapchain",
			defines: ["voidVulkan"],
			runs: passes("vulkan swapchain:"),
		});
		list.push({
			name: "vulkanTurn",
			defines: ["voidVulkan"],
			runs: passes("vulkan turn: 0 validation errors", [[], ["VULKAN_TURN_SAMPLES=4"]]),
		});
	} else {
		list.push({ name: "fbTrap", release: true, runs: [refused(["the framebuffer is"], [])] });
	}
	if (hostOs != "windows") {
		list.push({
			name: "viewsDeviceFirst",
			alone: true,
			runs: passes("views device first:"),
		});
	}
	if (hostOs != "linux") {
		list.push({ name: "alternatingSprites", release: true, runs: passes("alternating sprites:") });
		list.push({ name: "windowDepth", runs: passes("window depth:", [[], ["VOID_SCREEN_DEPTH=1"]]) });
		list.push({ name: "imagePending2d", release: true, runs: passes("image pending 2d:") });
	}
	if (hostOs == "windows") {
		const says = ["^Win32 client-size: 0 failure"];
		list.push({
			name: "winWindowSize",
			alone: true,
			runs: [{ says }, { env: ["VOID_WINDOW_HIGH_DPI=0"], says }],
		});
	}
	if (hostOs == "macos") {
		list.push({ name: "doorImages", alone: true, runs: passes("door images:") });
		list.push({ name: "macViews", alone: true, runs: passes("mac views:") });
		list.push({
			name: "metalReadback",
			alone: true,
			runs: [
				...passes("metal readback"),
				...passes("metal readback: a grab before", [["VOID_READBACK_OPEN=1"]]),
			],
		});
		list.push({ name: "gpuTimer", alone: true, runs: passes("gpu timer") });
	}
	return list;
}

const AWAITS: Check = {
	name: "awaitInApp",
	defines: ["voidDummy"],
	runs: passes("await in an app:", [["VOID_DUMMY_FRAMES=1000000"]]),
};

const THROWN: Check = {
	name: "thrownInApp",
	defines: ["voidDummy"],
	runs: ["init", "frame", "timer", "event"].map((place: string): Run => refused(
		[`^Error: unhandled exception: thrown in ${place}`],
		["VOID_DUMMY_FRAMES=1000000", `VOID_THROW_IN=${place}`],
		"1",
	)),
};

export function integrationChecks(hostOs: string, inputs: LazyPath[], screen: Screen): BuildNode[] {
	return [
		...judged(AWAITS, inputs, { xvfb: "", needs: [] }),
		...judged(THROWN, inputs, { xvfb: "", needs: [] }),
		...checks(hostOs).flatMap((check: Check): BuildNode[] => judged(check, inputs, screen)),
	];
}

// A visible focused window, which macWindow takes full screen: run it when src/platform/macos,
// src/host/bridgeEmbed.m or tests/capture/capture.c changed, with nobody at the screen.
const SHOWN: Check[] = [
	["framePacing", "frame pacing"],
	["macWindow", "macOS window:"],
	["macWindowEscape", "macOS escape:"],
	["macWindowFps", "macOS frame rate:"],
].map(([name, line]): Check => ({ name, alone: true, runs: passes(line, [["VOID_QUIET_WINDOW="]]) }));

export function shownWindowChecks(inputs: LazyPath[], screen: Screen): BuildNode[] {
	return SHOWN.flatMap((check: Check): BuildNode[] => judged(check, inputs, screen));
}
