// The frames of tests/capture3d/captures.ms: one program draws every configuration, and
// tests/capture3d/judge3d.ms compares the frames with the committed ones and with each other.
import {
	BuildNode,
	Executable,
	LazyPath,
	Optimize,
	addArgs,
	addFileArg,
	executable,
	path,
	runArtifact,
} from "std/build";
import { Run, Screen, captured, refused } from "./runs";

interface Capture {
	name: string;
	// The committed frames it must draw; without one it is judged by what it says or by a relation.
	golden?: string;
	run?: Run;
	controls?: Run[];
}

const TEXTURED: Run = {
	says: ["^PASS textured frame: uv orientation, exact texels, texel times light, lifetime$"],
	lines: 4,
	line: "^textured frame: frame [0-9]* checked$",
};
const GLTF: Run = {
	says: ["^PASS gltf frame: texels, factor, both sides, culling, rollback, release$"],
	lines: 4,
	line: "^gltf frame: frame [0-9]* checked$",
};
const UNLIT: Run = {
	says: ["^PASS unlit frame: "],
	lines: 4,
	line: "^unlit frame: frame [0-9]* checked$",
};
const CAMERA_RIG: Run = {
	says: ["^PASS camera rig:"],
	lines: 8,
	line: "^camera rig: pair [0-9]* matched RGBA$",
};
const REPARENT: Run = { says: ["^PASS reparent: 8 RGBA pairs"] };
const PERSPECTIVE: Run = {
	says: [
		"^PASS perspective frame: retained views, culling, nearest and off-center picks, lit pixels$",
		"^perspective frame: frame 1 opaque=4 culled=4 nearest=2 offcenter=3$",
		"^perspective frame: frame 6 opaque=4 culled=4 nearest=6 offcenter=7$",
		"^perspective frame: frame 11 opaque=5 culled=3 nearest=6 offcenter=7$",
		"^perspective frame: frame 16 opaque=4 culled=4 nearest=2 offcenter=3$",
	],
};
const DISTANT_CAMERA = refused(
	[
		"^FAIL perspective frame: culling count at frame 0: opaque=0 culled=8, expected opaque=4 culled=4$",
	],
	["VOID_PERSPECTIVE_SHIFT_CONTROL=1"],
);
const LIT_TEXEL = refused(
	["^FAIL unlit frame: quad 0 texel 0 channel"],
	["VOID_UNLIT_LIT_CONTROL=1"],
);
const LOST_ROLL = refused(
	["^FAIL camera rig: rig/manual pixels differ at frame 3"],
	["VOID_CAMERA_RIG_ROLL_CONTROL=1"],
);
const KEPT_PLACE = refused(
	["order pixel at pair 2|RGBA differs at frame 5"],
	["VOID_REPARENT_SKIP_MOVE_CONTROL=1"],
);
const KEPT_ORDER = refused(["order pixel at pair 3"], ["VOID_REPARENT_SKIP_ORDER_CONTROL=1"]);

const CAPTURES: Capture[] = [
	{ name: "campfire", golden: "before" },
	{ name: "palette", golden: "m3palette" },
	{ name: "preview", golden: "m3preview" },
	{ name: "direct", golden: "m3direct" },
	{ name: "depth", golden: "m3depth" },
	{ name: "rebuild", golden: "before" },
	{ name: "spin", golden: "m6spin" },
	{ name: "particles", golden: "m11particles" },
	{ name: "particlesRebuild", golden: "m11particles" },
	{ name: "look", golden: "m11look" },
	{ name: "greyDirect", golden: "m12greydirect" },
	{ name: "greyCpu", golden: "m12greydirect" },
	{ name: "greyPalette", golden: "m12greypalette" },
	{ name: "forward", golden: "m14forward" },
	{ name: "anchor", golden: "m16anchor" },
	{ name: "hud" },
	{ name: "hudUnder" },
	{ name: "perspective", golden: "m21perspective", run: PERSPECTIVE, controls: [DISTANT_CAMERA] },
	{ name: "textured", golden: "m22textured", run: TEXTURED },
	{ name: "texturedPixelArt", golden: "m22texturedpixelart", run: TEXTURED },
	{ name: "texturedOutline", golden: "m22texturedoutline", run: TEXTURED },
	{ name: "texturedRebuild", golden: "m22textured", run: TEXTURED },
	{ name: "gltf", golden: "m23gltf", run: GLTF },
	{ name: "gltfPixelArt", golden: "m23gltfpixelart", run: GLTF },
	{ name: "gltfRebuild", golden: "m23gltf", run: GLTF },
	{ name: "unlit", run: UNLIT, controls: [LIT_TEXEL] },
	{ name: "unlitPixelArt", run: UNLIT, controls: [LIT_TEXEL] },
	{ name: "cameraRig", run: CAMERA_RIG, controls: [LOST_ROLL] },
	{ name: "cameraRigPixelArt", run: CAMERA_RIG, controls: [LOST_ROLL] },
	{ name: "reparent", run: REPARENT, controls: [KEPT_PLACE, KEPT_ORDER] },
	{ name: "reparentPixelArt", run: REPARENT, controls: [KEPT_PLACE, KEPT_ORDER] },
];

function named(name: string, run: Run): Run {
	return { ...run, env: [`VOID_CAPTURE3D=${name}`, ...(run.env ?? [])] };
}

function judged(
	judge: Executable,
	words: string[],
	frames: LazyPath[],
	after: string[],
): BuildNode {
	const command = runArtifact(judge, words, {
		inputs: [path("../../tests/golden3d"), path("../../tests/PENDING.md")],
		expectExitCode: 0,
		description: `frames: ${words.join(" ")} ${after.join(" ")}`.trim(),
	});
	for (const dir of frames) {
		command.addFileArg(dir);
	}
	command.addArgs(after);
	return command;
}

export function captureChecks(inputs: LazyPath[], screen: Screen, backend: string): BuildNode[] {
	const defines = screen.defines ?? [];
	const program = executable({
		entry: path("../../tests/capture3d/captures.ms"),
		// Every pixel of a build into memory is this program's own work.
		optimize: defines.length > 0 ? Optimize.ReleaseSafe : Optimize.Debug,
		defines,
	});
	const judge = executable({ entry: path("../../tests/capture3d/judge3d.ms") });
	const nodes: BuildNode[] = [];
	const frames = new Map<string, LazyPath>();
	const framesOf = (name: string): LazyPath => {
		const dir = frames.get(name);
		if (dir == null) {
			throw new Error(`no capture named ${name}`);
		}
		return dir;
	};
	for (const capture of CAPTURES) {
		const dir = captured(
			program,
			named(capture.name, capture.run ?? { says: [] }),
			inputs,
			screen,
			"capture",
		);
		frames.set(capture.name, dir);
		if (capture.golden != null) {
			nodes.push(judged(judge, ["golden", backend, capture.golden], [dir], []));
		} else if (dir.producer != null) {
			nodes.push(dir.producer);
		}
		for (const control of capture.controls ?? []) {
			const refusedRun = captured(
				program,
				named(capture.name, control),
				inputs,
				screen,
				"capture",
			);
			if (refusedRun.producer != null) {
				nodes.push(refusedRun.producer);
			}
		}
	}
	const relation = (words: string[], names: string[], after: string[] = []): void => {
		nodes.push(judged(judge, words, names.map(framesOf), after));
	};
	// The look schedule swaps the palette and greys the look, then puts both back before frame 16.
	relation(["same"], ["look", "palette"], ["1", "16"]);
	relation(["grey"], ["direct", "greyDirect"]);
	relation(["flame"], ["forward"]);
	relation(["anchor"], ["forward", "anchor"]);
	relation(["hud"], ["campfire", "hud", "hudUnder"]);
	return nodes;
}
