import {
	Arg,
	BuildNode,
	Command,
	LazyPath,
	Optimize,
	addArgs,
	addFileArg,
	addFileInput,
	addPrefixedOutputDirectoryArg,
	addPrefixedOutputFileArg,
	describe,
	executable,
	expectStdOutEqual,
	expectStdOutMatch,
	file,
	fail,
	findProgram,
	glob,
	host,
	mscExe,
	option,
	path,
	project,
	removeDirTree,
	runArtifact,
	step,
	systemCommand,
	test,
	testExecutable,
} from "std/build";
import { exists, readFile } from "std/fs";
import { basename, dirname } from "std/fs/path";
import { allocations, benchCounters, modulesOff } from "./tools/build/budgets";
import { captureChecks } from "./tools/build/captures";
import { integrationChecks, shownWindowChecks } from "./tools/build/integration";
import { readbackChecks, readbackCpuChecks } from "./tools/build/readback";
import { MEMORY, Screen, XVFB_SCREEN, windowsConsole } from "./tools/build/runs";
import { stops, stopsAnswers } from "./tools/build/stops";

project({
	entry: "./src/examples/main2d.ms",
	fmt: {
		printWidth: 100,
		tabWidth: 4,
		useTabs: true,
	},
	deps: {
		pulse: "file:../pulse",
	},
	package: {
		name: "@metascript/void",
		version: "0.0.4",
		description: "WebGPU game engine for MetaScript",
		license: "MIT",
		files: ["src/**/*.ms", "src/**/*.wms"],
	},
});

const chosenTests = option(
	"tests",
	"only these test files, one -Dtests= each (the gate runs every one by default)",
	[] as string[],
);

const SHARDS = 6;
const MODULES = [
	"voidProfiler",
	"voidShaper",
	"voidSdfText",
	"voidColourEmoji",
	"voidSvg",
	"voidSprites",
	"voidTextOutline",
	"voidCff",
].map((name: string): string => `-d:${name}`);
const DUMMY = "-d:voidDummy";
const BACKENDS: string[][] = [
	["--os=windows"],
	["--os=windows", "-d:voidGlCore"],
	["--os=windows", "-d:voidVulkan"],
	["--os=linux"],
	["--os=linux", "-d:voidVulkan"],
	["--full", "--os=android", "--cpu=arm64", "--cc=clang"],
	["--full", "--os=android", "--cpu=arm64", "--cc=clang", "-d:voidVulkan"],
	["--os=macos"],
	["--full", "--os=ios", "--cpu=arm64", "--cc=clang"],
	["--full", "--os=emcc", "-d:webgpu"],
	["--full", "--os=emcc", "-d:webgl2"],
	[DUMMY],
];

const hostOs = host().os;
// An installed msc sits in `bin/` with std one level up; a build host's and a checkout's sit beside it.
const mscDir = dirname(mscExe());
const mscHome = exists(`${mscDir}/std`) ? mscDir : dirname(mscDir);
if (!exists(`${mscHome}/std`)) {
	throw new Error(`no std beside ${mscExe()} or one level above it`);
}
const std = path(`${mscHome}/std`);
const sources = [path("src"), path("../pulse/src"), path("../yoga/src"), std];
const index = path("src/test/index.ms");
// What the tests open while they run; a test node's depfile names only what its compile read.
const readByTests = [path("src"), path("tests"), path("assets"), ...glob("deps/ucd/*")];

// Nodes that compile at once write one local cache unless each names its own.
function ownCache(name: string): string {
	return `--cache-dir=out/gate-cache/${name}`;
}

function ran(entry: LazyPath, args: string[], what: string): BuildNode {
	const t = test({ entry, args: [ownCache(basename(entry.sub).replace(".ms", "")), ...args] });
	for (const file of readByTests) {
		t.addFileInput(file);
	}
	t.describe(`test ${what}`);
	return t;
}

// One compile for each configuration, its binary run once for each shard; each run leaves its counts.
function indexCounts(args: string[], what: string): LazyPath[] {
	const compiled = testExecutable({
		maxRss: 8e9,
		entry: index,
		args: [ownCache(what.replace(" ", "-")), "--trimpath", ...args],
	});
	const counts: LazyPath[] = [];
	for (let i = 0; i < SHARDS; i++) {
		const run = runArtifact(compiled, [`--shard=${i}/${SHARDS}`], {
			inputs: readByTests,
			expectExitCode: 0,
			description: `test index ${i + 1}/${SHARDS}, ${what}`,
		});
		counts.push(run.addPrefixedOutputFileArg("--counts=", "counts"));
	}
	return counts;
}

// A module's tests exist only under its -d: flag, so an equal count means the flags reached no code.
const moreWithModules =
	'shards=$1; shift; cat "$@" | awk -v shards="$shards" \'NR <= shards { off += $1; next } { on += $1 } ' +
	'END { print off " tests with modules off, " on " with modules on"; exit !(off > 0 && on > off) }\'';

function text(file: LazyPath): string {
	const read = readFile(file.resolved());
	if (!read.ok) {
		throw new Error(`cannot read ${file.sub}`);
	}
	return read.value;
}

const testFiles = glob("src/test/*Check.ms");
// A test only the dummy device runs sits in a `when (voidDummy)` block of its file.
const dummyFiles = testFiles.filter((file: LazyPath): boolean =>
	text(file)
		.split("\n")
		.some(
			(line: string): boolean =>
				line.startsWith("when (") &&
				line.includes("voidDummy") &&
				!line.includes("!voidDummy"),
		),
);
const unknown = chosenTests.filter(
	(name: string): boolean =>
		!testFiles.some((file: LazyPath): boolean => file.sub.endsWith(name)),
);
if (unknown.length > 0) {
	throw new Error(`-Dtests names no file of src/test/*Check.ms: ${unknown.join(", ")}`);
}

export const tests = systemCommand(["bash", "-c", moreWithModules, "counts", `${SHARDS}`], {
	expectExitCode: 0,
	description: "the test index, every module off and every module on",
});
for (const counts of indexCounts([], "modules off")) {
	tests.addFileArg(counts);
}
for (const counts of indexCounts(MODULES, "modules on")) {
	tests.addFileArg(counts);
}

// One compile of `entry`, then one run for each file; a file the binary does not know runs nothing and
// exits 0, so each must leave a passed test.
const everyFileRan =
	'for f in "$@"; do read -r passed failed < "$f"; [ "$passed" -gt 0 ] || { echo "$f: no test ran"; exit 1; }; done';

function eachInItsProcess(
	entry: LazyPath,
	files: LazyPath[],
	args: string[],
	what: string,
	suffix: string = "",
): Command {
	const compiled = testExecutable({ entry, args: ["--trimpath", ...args], maxRss: 8e9 });
	const all = systemCommand(["bash", "-c", everyFileRan, "counts"], {
		expectExitCode: 0,
		description: what,
	});
	for (const file of files) {
		const run = runArtifact(compiled, [`--module=${file.resolved()}`], {
			inputs: readByTests,
			expectExitCode: 0,
			description: `test ${file.sub}${suffix}`,
		});
		all.addFileArg(run.addPrefixedOutputFileArg("--counts=", "counts"));
	}
	return all;
}

function dummyDevice(): BuildNode {
	const indexed = text(index);
	for (const file of dummyFiles) {
		if (!indexed.includes(`"./${basename(file.sub).replace(".ms", "")}"`)) {
			throw new Error(`${file.sub} has a dummy-device block, so src/test/index.ms has to import it`);
		}
	}
	return eachInItsProcess(
		index,
		dummyFiles,
		[ownCache("dummy"), DUMMY],
		"the test files with a dummy-device block, on that device",
		", dummy device",
	);
}

export const dummy = dummyDevice();

// A home named by its commit is that build; `BUILD` beside such homes names the last synced one, which may be another.
const nameCompiler =
	'"$1" --version && echo "$1" || exit 1; name=${2##*/}; ' +
	'if [[ $name =~ ^[0-9a-f]{7,40}$ ]]; then echo "commit $name"; elif [ -f "$2/BUILD" ]; then cat "$2/BUILD"; ' +
	'else echo "nothing names the commit of $1"; exit 1; fi';
export const compiler = systemCommand(["bash", "-c", nameCompiler, "compiler", mscExe(), mscHome], {
	expectExitCode: 0,
	description: "the compiler under test names its commit",
});
compiler.hasSideEffects = true;

const DESKTOPS = ["linux", "macos", "windows"];
// A top-level block that names another desktop system and neither this one nor the dummy device
// holds tests that no step here compiles.
function testsElsewhere(file: LazyPath): number {
	let condition = "";
	let count = 0;
	for (const line of text(file).split("\n")) {
		if (line.startsWith("when (") || line.startsWith("} else when (")) {
			condition = line.replaceAll("!voidDummy", "");
		} else if (line.startsWith("}")) {
			condition = "";
		} else if (
			line.startsWith('\ttest "') &&
			!condition.includes(hostOs) &&
			!condition.includes("voidDummy") &&
			DESKTOPS.some((os: string): boolean => condition.includes(os))
		) {
			count += 1;
		}
	}
	return count;
}

function notRunHere(): string[] {
	const lines = [`NOT RUN on ${hostOs}: the tests below, which only another system compiles`];
	for (const file of [...glob("src/test/*.ms"), ...glob("tests/isolated/*.ms")]) {
		const count = testsElsewhere(file);
		if (count > 0) {
			lines.push(`  ${count} in ${file.sub}`);
		}
	}
	if (hostOs == "linux") {
		lines.push(
			"NOT READ on linux: pixels; a file with a dummy-device block runs on that device, which draws nothing",
		);
	}
	return lines;
}

export const elsewhere = systemCommand(
	["bash", "-c", 'printf "%s\\n" "$@"', "elsewhere", ...notRunHere()],
	{
		expectExitCode: 0,
		description: `what the gate does not run on ${hostOs}`,
	},
);
elsewhere.hasSideEffects = true;

export const shaders = systemCommand(["bash", path("scripts/regen-shaders.sh"), "--check"], {
	env: { MSC: mscExe() },
	inputs: [...sources, path("tools")],
	expectExitCode: 0,
	description: "the generated shader modules are fresh",
});

export const backends = step({
	description: "every backend type-checks",
	inputs: BACKENDS.map((target: string[]): BuildNode => {
		const argv: Arg[] = [mscExe(), "check"];
		for (const flag of target) {
			argv.push(flag);
		}
		argv.push(path("tests/integration/backendContract.ms"));
		return systemCommand(argv, {
			inputs: sources,
			expectExitCode: 0,
			description: `check ${target.join(" ")}`,
		});
	}),
});

const evidence = [...sources, path("tests"), path("assets")];
const python = findProgram(["python3", "python"]);

function command(argv: Arg[], description: string, inputs: LazyPath[] = evidence): Command {
	return systemCommand(argv, { env: { MSC: mscExe() }, inputs, expectExitCode: 0, description });
}

function bundle(entry: string, backend: string): LazyPath {
	const built = command(
		[
			mscExe(),
			"build",
			"--target=js",
			backend == "gl" ? "-d:webgl2" : "-d:webgpu",
			path(`src/examples/${entry}.jms`),
		],
		`build ${entry} for ${backend}`,
	);
	return built.addPrefixedOutputFileArg("--output=", `${entry}-${backend}.js`);
}

function harness(name: string, bundled: LazyPath, words: string[]): BuildNode {
	const argv: Arg[] = ["node", path(`tests/js/${name}.mjs`), bundled];
	for (const word of words) {
		argv.push(word);
	}
	return command(argv, `${name} ${words.join(" ")}`, [path("tests/js")]);
}

function jsHarnesses(): BuildNode[] {
	const nodes: BuildNode[] = [harness("webgl2FrameHarness", bundle("webgl2JsFrame", "gl"), [])];
	for (const backend of ["gl", "gpu"]) {
		const views = bundle("viewsJsEntry", backend);
		const window = bundle("windowJsEntry", backend);
		for (const minified of [[] as string[], ["--minify"]]) {
			nodes.push(harness("gpuLostHarness", views, [backend, "views", ...minified]));
			nodes.push(harness("gpuLostHarness", window, [backend, "window", ...minified]));
			nodes.push(harness("gpuViewsHarness", views, [backend, ...minified]));
		}
	}
	return nodes;
}

// A command and not test(): msc writes no depfile for a JavaScript test.
function jsTarget(modules: string[], what: string): BuildNode {
	const argv: Arg[] = [mscExe(), "test", "--target=js", "-d:webgpu", ownCache(`js-${what}`)];
	for (const flag of modules) {
		argv.push(flag);
	}
	argv.push(path("tests/js/targetCheck.ms"));
	return command(argv, `test JS target, ${what}`);
}

// msc test --target=js names its output folder by the file, not the flags: two runs at once mix.
function jsTargets(): BuildNode[] {
	const off = jsTarget([], "modules-off");
	const on = jsTarget(MODULES, "modules-on");
	on.deps.push(off);
	return [off, on];
}

export const js = step({
	description: "the JavaScript target: refusals, lost devices, views and one WebGL2 frame",
	inputs: [...jsTargets(), ...jsHarnesses()],
});

function guest(name: string, inPage: boolean = false): BuildNode {
	const argv: Arg[] = [mscExe(), "run", "--target=raiser"];
	if (inPage) {
		argv.push("--os=emcc");
	}
	argv.push(path(`tests/raiser/${name}.ms`));
	const run = command(argv, `Raiser guest ${name}${inPage ? " in a page" : ""}`);
	run.expectStdOutEqual("ok\n");
	return run;
}

export const raiser = step({
	description: "what a Raiser guest imports and runs",
	inputs: [
		command(
			[mscExe(), "check", "--target=raiser", path("tests/raiser/guestValues.ms")],
			"Raiser guest guestValues",
		),
		guest("particleEffectJson"),
		guest("particleSystem"),
		guest("appMaterialFamily"),
		guest("loads"),
		guest("loads", true),
	],
});

function rangeSpan(): BuildNode {
	if (python === "") {
		return fail("tests/isolated/rangeSpan.py needs python3 or python on PATH");
	}
	const run = command(
		[python, path("tests/isolated/rangeSpan.py")],
		"noteRange refuses truncated spans",
	);
	run.expectStdOutMatch("PASS noteRange spans:");
	return run;
}

// The Linux hosts have no GL context, so there a file that opens a device runs on the dummy one, which
// counts its uploads and draws nothing. Its pixels are read back on Windows (WARP) and on a Mac (Metal).
function onDummyDevice(file: LazyPath): boolean {
	return hostOs == "linux" && text(file).includes("voidDummy");
}

function isolatedTests(): BuildNode[] {
	const entry = path("tests/isolated/index.ms");
	const files = glob("tests/isolated/*.ms").filter((file: LazyPath): boolean =>
		text(file).includes('\ntest "'),
	);
	const dummies = files.filter(onDummyDevice);
	const others = files.filter((file: LazyPath): boolean => !onDummyDevice(file));
	const runs: BuildNode[] = [
		eachInItsProcess(entry, others, [ownCache("isolated")], "each isolated test file ran"),
	];
	if (dummies.length > 0) {
		runs.push(
			eachInItsProcess(
				entry,
				dummies,
				[ownCache("isolated-dummy"), DUMMY],
				"each isolated test file ran on the dummy device",
				", dummy device",
			),
		);
	}
	return runs;
}

export const isolated = step({
	description: "the tests that need a process of their own",
	inputs: [
		...isolatedTests(),
		ran(
			path("tests/isolated/colourMemory/colourRefusal.ms"),
			["-d:voidColourEmoji"],
			"a malformed colour PNG stays refused",
		),
		ran(
			path("tests/isolated/stockRegistered/check.ms"),
			[DUMMY],
			"a build tells which stock rows it holds",
		),
		ran(
			path("tests/isolated/stockRegistered/gltfAssets.ms"),
			[DUMMY],
			"glTF assets bring the rows of a model loaded while running",
		),
		...(hostOs == "windows"
			? [ran(path("tests/isolated/removedDevice/wakesTheWindow.ms"), [], "a removed device wakes the window")]
			: []),
		ran(
			path("src/test/liveCheck.ms"),
			["-d:voidLiveAssets", DUMMY],
			"files edited while the program runs",
		),
		rangeSpan(),
	],
});

const sameLayout =
	'mkdir -p "$1" && INSTANCE_LAYOUT_DIR="$1" "$MSC" run "$2" && diff --strip-trailing-cr "$1/instanceLayout.ms" "$3"';
function instanceLayout(): BuildNode {
	const run = command(
		["bash", "-c", sameLayout, "layout"],
		"src/void2d/instanceLayout.ms is what its script generates",
	);
	const _made = run.addPrefixedOutputDirectoryArg("", "layout");
	run.addFileArg(path("scripts/instanceLayout.ms"));
	run.addFileArg(path("src/void2d/instanceLayout.ms"));
	return run;
}

export const contracts = step({
	description: "generated layout, the public C pass and the oracle case ids",
	inputs: [
		instanceLayout(),
		command(
			["sh", path("scripts/checkBridgePass.sh")],
			"only the door header offers begin, end and commit",
		),
		command(
			["sh", path("scripts/oracle.test.sh")],
			"invalid and duplicate oracle ids fail closed",
			[path("scripts"), ...evidence],
		),
	],
});

export const loader = step({
	description: "what a native and a JavaScript program ask of a server, and what stays on disk",
	inputs: ["fileLoad", "fileStore"].map(
		(name: string): BuildNode =>
			command(["node", "--test", path(`scripts/${name}.test.mjs`)], `${name} against a local server`, [
				path("scripts"),
				...evidence,
			]),
	),
});

const display = hostOs == "windows" ? [windowsConsole()] : [];
const xvfb = hostOs == "linux" ? findProgram(["xvfb-run"]) : "";
const screen: Screen = { xvfb, needs: display };

export const readback = step({
	description: "scenes drawn, read back and judged, each with a control that must be refused",
	inputs:
		hostOs == "linux" && xvfb === ""
			? [fail("readback on Linux draws into Xvfb: no xvfb-run on PATH")]
			: readbackChecks(evidence, screen),
});

export const readbackCpu = step({
	description: "the readback programs drawn by a CPU build (-d:voidCpu), on any system",
	inputs: readbackCpuChecks(evidence),
});

export const integration = step({
	description: "void2d, the door, host views and device loss, each with its named misuse",
	inputs:
		hostOs == "linux" && xvfb === ""
			? [fail("integration on Linux draws into Xvfb: no xvfb-run on PATH")]
			: integrationChecks(hostOs, evidence, screen),
});

export const shownWindow = step({
	description: "how a visible, focused macOS window behaves; it takes the screen",
	inputs:
		hostOs == "macos"
			? shownWindowChecks(evidence, screen)
			: [fail("shownWindow drives AppKit; run it on a Mac nobody is using")],
});

// A windowed app never ends by itself, so one that did has drawn nothing.
const STAYS_OPEN =
	'"$1" & app=$!; sleep 5; if kill -0 $app 2> /dev/null; then kill $app; wait $app; exit 0; fi; ' +
	'wait $app; echo "the demo ended by itself within 5 s, exit $?"; exit 1';

function demoRuns(): BuildNode {
	const argv: Arg[] = xvfb === "" ? [] : [xvfb, "-a", "-s", XVFB_SCREEN];
	for (const word of ["bash", "-c", STAYS_OPEN, "demo"]) {
		argv.push(word);
	}
	argv.push(executable({ entry: path("src/examples/main2d.ms") }));
	const run = systemCommand(argv, {
		env: { VOID_QUIET_WINDOW: "1" },
		inputs: evidence,
		expectExitCode: 0,
		description: "the 2D demo builds and still runs after 5 s",
	});
	for (const node of display) {
		run.deps.push(node);
	}
	return run;
}

export const demo = step({
	description: "the 2D demo builds and keeps its window",
	inputs: [demoRuns()],
});

export const captures3d = step({
	description: "the void3d frames against the committed ones and against each other",
	// GL core has no committed frames, and the @cpu budgets were recorded on x86_64 Linux.
	inputs:
		hostOs == "linux"
			? captureChecks(evidence, MEMORY, "cpu")
			: captureChecks(evidence, screen, hostOs == "windows" ? "d3d12" : "metal"),
});

// glob() answers [] for a folder that moved, and a step over nothing would pass.
function each(
	pattern: string,
	files: LazyPath[],
	node: (file: LazyPath) => BuildNode,
): BuildNode[] {
	return files.length > 0 ? files.map(node) : [fail(`no file to check in ${pattern}`)];
}

const sourceRules = executable({ entry: path("tools/sourceRules.ms") });

function sourceRule(rule: string, what: string): BuildNode {
	return runArtifact(sourceRules, [rule], {
		inputs: [path("src"), path("tests"), path("docs/VOID3D.md")],
		expectExitCode: 0,
		description: what,
	});
}

export const rules3d = step({
	description: "void3d's source rules: entries that call main, the pending list",
	inputs: [
		sourceRule("mains", "every example that declares main() calls it"),
		sourceRule("pending", "every pending row has its sentinel and every sentinel its row"),
	],
});

export const columns3d = step({
	description: "void3d's lines are at most 100 columns",
	inputs: [sourceRule("columns", "no void3d line over 100 columns")],
});

// A phone's entry builds only for that phone, and main2d is the project's own entry.
function runsOnTheHost(file: LazyPath): boolean {
	const name = basename(file.sub);
	return (
		!name.startsWith("ios") &&
		!name.startsWith("android") &&
		name != "main2d.ms" &&
		text(file)
			.split("\n")
			.some(
				(line: string): boolean =>
					line.startsWith("function main(") || line.startsWith("export function main("),
			)
	);
}

const EXAMPLES = "src/examples/*.ms";
export const entries = step({
	description: "the example entries build",
	inputs: each(
		EXAMPLES,
		glob(EXAMPLES).filter(runsOnTheHost),
		(entry: LazyPath): BuildNode => executable({ entry }),
	),
});

// A message of src/host/bridge.c, which every system compiles; a Windows binary keeps no names.
const HOST_BRIDGE = "before voidRun or voidViewCreate chose a driver";
// The linker drops a host nothing calls, so this sees a decoder that calls the host, not an import.
const decodesAlone =
	'[ "$("$1" | tr -d "\\r" | tr "\\n" " ")" = "true false " ] || { echo "wrong answers"; exit 1; }; ' +
	'grep -aq "$3" "$2" || { echo "$3 is not in a program that links the host: this check sees nothing"; exit 1; }; ' +
	'! grep -aq "$3" "$1" || { echo "the decoder links the host bridge"; exit 1; }';

function layers3d(): BuildNode[] {
	const both = executable({ entry: path("tests/integration/bothLayers.ms") });
	const decoder = executable({ entry: path("tests/integration/gltfCpu.ms") });
	// A linker drops the host from a program that calls none of it, so the control opens a window.
	const windowed = executable({ entry: path("src/examples/mainCampfire.ms") });
	const resolved = runArtifact(both, [], {
		expectExitCode: 0,
		description: "a name void2d and void3d share resolves to its own layer's",
	});
	resolved.expectStdOutMatch("PASS both layers");
	const alone = systemCommand(
		["bash", "-c", decodesAlone, "decoder", decoder, windowed, HOST_BRIDGE],
		{
			expectExitCode: 0,
			description: "glTF, GLB and image decoding run without the host bridge",
		},
	);
	return [resolved, alone];
}

export const layers = step({
	description: "what a program takes from each layer",
	inputs: layers3d(),
});

function opensWindow(source: string): boolean {
	return ["voidRun", "viewCreate(", "openSurface("].some(
		(call: string): boolean => source.includes(call),
	);
}

function stopsOf(pattern: string): BuildNode[] {
	return each(
		pattern,
		glob(pattern),
		(file: LazyPath): BuildNode =>
			stops(file, text(file), readByTests, opensWindow(text(file)) ? display : []),
	);
}

export const stops3d = step({
	description: "void3d's misuse stops and names the call",
	inputs: [
		stopsAnswers(),
		...["tests/aborts3d/*.ms", "tests/aborts3d/cases/*.ms"].flatMap(
			(pattern: string): BuildNode[] => stopsOf(pattern),
		),
	],
});

function oracle(cases: LazyPath): BuildNode {
	return systemCommand(["sh", path("scripts/oracle.sh"), "check", cases.sub], {
		env: { MSC: mscExe(), PYTHON: python },
		inputs: evidence,
		expectExitCode: 0,
		description: `${basename(cases.sub)} agrees with Heaps, or differs as declared`,
	});
}

// msc writes the C it emits under out/debug of the folder it runs in.
const emitInto =
	'mkdir -p "$1" && cd "$1" && "$MSC" build "$2" --emit=c --cache-dir="$1/cache" && rm -rf "$1/cache"';

function allocation(): BuildNode {
	const emitted = command(["bash", "-c", emitInto, "emit"], "emit the C of the frame paths");
	const dir = emitted.addPrefixedOutputDirectoryArg("", "c");
	emitted.addArgs([path("tests/capture3d/framePaths.ms").resolved()]);
	const read = runArtifact(executable({ entry: path("tools/allocation3d.ms") }), [], {
		expectExitCode: 0,
		description: "the functions a frame runs copy no array and build no string",
	});
	read.addFileArg(dir.file("out/debug"));
	return read;
}

export const allocation3d = step({
	description: "void3d's frame allocates nothing, read in the emitted C",
	inputs: [allocation()],
});

export const stops2d = step({
	description: "misuse of void2d, the door and the device stops and names the call",
	inputs: [stopsAnswers(), ...stopsOf("tests/aborts/cases/*.ms")],
});

// The first line of a file holds `// expect: <line>:<column> <message>`, or `ok`. A place in another file
// starts with that file's path.
const REFUSES =
	'source=$1 name=$2 define=$3; want=$(sed -n "1s#^// expect: ##p" "$source" | tr -d "\\r"); ' +
	'[ -n "$want" ] || { echo "$name expects nothing"; exit 1; }; ' +
	'log=$("$MSC" check --colors=off $define "$source" 2>&1); code=$?; ' +
	'place=${want%% *}; [[ $place == *.ms:* ]] || place=$name:$place; if [ "$want" = ok ]; then [ $code -eq 0 ] || { grep "^error: " <<< "$log"; exit 1; }; exit 0; fi; ' +
	'at=$(grep -A1 "^error: " <<< "$log" | grep -A1 -m1 -F -- "${want#* }" | sed -n "s/.*--> //p" | tr "\\\\" /); ' +
	'[ $code -ne 0 ] && [[ $at == *"$place" ]] || ' +
	'{ echo "$name was not refused at $want, exit $code, got: $at"; grep -A1 "^error: " <<< "$log"; exit 1; }';

function refusedByCheck(file: LazyPath, define: string): BuildNode {
	return command(
		["bash", "-c", REFUSES, "refusal", file, file.sub, define],
		`msc check answers ${file.sub}`,
	);
}

const REFUSALS = "tests/refusals/*.ms";
const REFUSALS_ES3 = "tests/refusals/webgl2/*.ms";
const REFUSALS_CPU = "tests/refusals/cpu/*.ms";
export const refusals = step({
	description: "shaders the macros refuse, at the line and with the message each file names",
	inputs: [
		...each(REFUSALS, glob(REFUSALS), (file: LazyPath): BuildNode => refusedByCheck(file, "")),
		...each(
			REFUSALS_ES3,
			glob(REFUSALS_ES3),
			(file: LazyPath): BuildNode => refusedByCheck(file, "-d:webgl2"),
		),
		...each(
			REFUSALS_CPU,
			glob(REFUSALS_CPU),
			(file: LazyPath): BuildNode => refusedByCheck(file, "-d:voidCpu"),
		),
	],
});

const NO_SKIP =
	'out=$("$MSC" test --colors=off "$@" 2>&1); code=$?; printf "%s\\n" "$out"; ' +
	'[ $code -eq 0 ] && grep -qE "^ +Tests +[0-9]+ passed \\([0-9]+\\)\\s*$" <<< "$out" || ' +
	'{ echo "exit $code, without a line that says every test passed"; exit 1; }';

function onDevice(name: string, define: string): BuildNode {
	const argv: Arg[] = ["bash", "-c", NO_SKIP, "device", ownCache(name)];
	if (define !== "") {
		argv.push(define);
	}
	const file = path(`src/test/${name}.ms`);
	argv.push(file);
	const run = command(argv, `test ${name} on this system's device`);
	if (opensWindow(text(file))) {
		for (const node of display) {
			run.deps.push(node);
		}
	}
	return run;
}

export const cpu = step({
	description: "the device of a CPU build, on any system",
	inputs: ["webgpuCpuCheck", "webgpuCpu3dCheck", "webgpuCpuTexturesCheck"].map(
		(check: string): BuildNode => onDevice(check, "-d:voidCpu"),
	),
});

const DEVICE_TESTS: string[][] =
	hostOs == "windows"
		? [
				["webgpuD3d12Check", ""],
				["doorZeroHandleCheck", ""],
				["doorComputeCheck", ""],
				["doorUniformCheck", ""],
				["doorStencilCheck", ""],
				["pipelinePrewarmCheck", ""],
				["webgpuGlCheck", "-d:voidGlCore"],
				["depthClampGlCheck", "-d:voidGlCore"],
				["wireframeGlCheck", "-d:voidGlCore"],
				["webgpuVulkanCheck", "-d:voidVulkan"],
			]
		: hostOs == "macos"
			? [["webgpuMetalCheck", ""], ["doorUniformCheck", ""]]
			: [];

export const devices = step({
	description: "each backend of this system on its own device, no test skipped",
	inputs:
		DEVICE_TESTS.length > 0
			? [
					...DEVICE_TESTS.map((row: string[]): BuildNode => onDevice(row[0], row[1])),
					...(hostOs == "windows" ? [stopsAnswers(), ...stopsOf("tests/aborts/d3d12/*.ms")] : []),
				]
			: [fail(`devices names no backend test for ${hostOs}: run it on Windows and on a Mac`)],
});

const CASES = "tests/oracle/*.cases";
export const oracles3d = step({
	description: "void3d against real Heaps' recorded answers",
	inputs:
		python === ""
			? [fail("scripts/oracle.sh needs python3 or python on PATH")]
			: each(CASES, glob(CASES), oracle),
});

const NDK_CLANG =
	"case $(uname -s) in Darwin) sdk=$HOME/Library/Android/sdk host=darwin exe= ;; Linux) sdk=$HOME/Android/Sdk host=linux exe= ;; " +
	"*) sdk=$HOME/AppData/Local/Android/Sdk host=windows exe=.exe ;; esac; " +
	"cc=${ANDROID_NDK:-$sdk/ndk/28.0.13004108}/toolchains/llvm/prebuilt/$host-x86_64/bin/clang$exe; " +
	'[ -f "$cc" ] || { echo "no NDK clang at $cc: set ANDROID_NDK"; exit 1; }; ' +
	'"$MSC" build "$2" $3 --os=android --cpu=arm64 --app=lib --cc="$cc --target=aarch64-linux-android26" --output="$1"';

function androidLibrary(backend: string, flags: string): BuildNode {
	const built = command(
		["bash", "-c", NDK_CLANG, "ndk"],
		`link the campfire for arm64 Android on ${backend}`,
	);
	built.addPrefixedOutputFileArg("", "libVoidAndroid.so");
	built.addFileArg(path("src/examples/androidCampfireEntry.ms"));
	built.addArgs([flags]);
	return built;
}

export const androidLib = step({
	description: "the arm64 library an Android app loads; needs the NDK",
	inputs: [androidLibrary("Vulkan", ""), androidLibrary("GLES", "-d:voidGles3")],
});

const SCREENSHOT =
	'adb=${ADB:-$(command -v adb || echo "$HOME/Library/Android/sdk/platform-tools/adb")}; ' +
	'device=$("$adb" devices | awk \'NR > 1 && $2 == "device" { print $1; exit }\'); ' +
	'[ -n "$device" ] || { echo "adb sees no device: set ADB, or start one"; exit 1; }; ' +
	'"$adb" -s "$device" shell pidof com.metascript.voidsample > /dev/null || ' +
	'{ echo "the app is not running on $device: tests/device/README.md"; exit 1; }; ' +
	'"$adb" -s "$device" exec-out screencap -p > "$1"';

function deviceFrame(): BuildNode {
	const shot = command(["bash", "-c", SCREENSHOT, "adb"], "the frame an Android device shows");
	const png = shot.addPrefixedOutputFileArg("", "device.png");
	shot.hasSideEffects = true;
	const judge = runArtifact(executable({ entry: path("tests/device/blankFrame.ms") }), [], {
		expectExitCode: 0,
		description: "the device's frame is not blank",
	});
	judge.addFileArg(png);
	return judge;
}

export const androidFrame = step({
	description: "the sample app on the attached Android device draws something",
	inputs: [deviceFrame()],
});

const PICTURE_ORACLES: string[][] = [
	["tests/oracle/captureCheck.ms", "the captures' antialiasing is true area"],
	["tests/oracle/textSdfCheck.ms", "the SDF captures read as true coverage"],
	["tests/golden/invariants.ms", "each committed golden holds what it must hold within itself"],
];

function judgesPictures(entry: string, what: string, defines: string[]): BuildNode {
	return runArtifact(executable({ entry: path(entry), defines }), [], {
		inputs: evidence,
		expectExitCode: 0,
		description: what,
	});
}

export const pictures = step({
	description: "the committed goldens against geometry, outlines and Pillow, with no device",
	inputs: [
		...PICTURE_ORACLES.map(
			(row: string[]): BuildNode => judgesPictures(row[0], row[1], [] as string[]),
		),
		judgesPictures(
			"tests/oracle/textOutlineCheck.ms",
			"the outline captures read as Pillow strokes",
			MODULES.map((flag: string): string => flag.slice("-d:".length)),
		),
		command(
			["sh", path("scripts/golden.sh"), "--self-check"],
			"golden.sh's verdict on fixed logs",
			[path("scripts"), path("tests/golden")],
		),
	],
});

// A validator writes beside the stages it reads, so it gets a copy: one file of each text, because three
// programs of four print a stage another has printed. A name's first dot starts the kind that picks its rules.
const VALIDATES =
	'set -o pipefail; mkdir -p "$1" && work=$(cd "$1" && pwd) && script=$(cd "$(dirname "$3")" && pwd)/$(basename "$3") && cd "$2" && ' +
	'ls | grep -E "$4" > "$work/names" && git hash-object --no-filters --stdin-paths < "$work/names" | paste -d " " - "$work/names" | ' +
	'awk \'{ kind = $2; sub(/^[^.]*/, "", kind); if (!seen[$1 kind]++) print $2 }\' > "$work/once" && ' +
	'[ -s "$work/once" ] && echo "$(grep -c . "$work/once") texts of $(grep -c . "$work/names") files" && ' +
	'xargs sh -c \'cp "$@" "$0/"\' "$work" < "$work/once" && sh "$script" "$work"';

function printedStages(): BuildNode[] {
	const printer = runArtifact(
		executable({ entry: path("tools/irPrograms.ms"), optimize: Optimize.ReleaseSafe }),
		[],
		{
			inputs: [...sources, path("tests/integration")],
			expectExitCode: 0,
			description: "print every shader stage in each language",
		},
	);
	const _modules = printer.addPrefixedOutputDirectoryArg("", "modules");
	printer.addArgs(["src/shader/dxbc", "src/shader/metallib", "--stages"]);
	const stages = printer.addPrefixedOutputDirectoryArg("", "stages");
	// The printed text is the same on every system, so each language is read where its compiler lives.
	const languages: [string, string][] =
		hostOs == "macos"
			? [["Msl", "[.]metal$"]]
			: [
					["Wgsl", "[.]wgsl$"],
					["Spirv", "[.]spv$"],
					["Glsl", "[.](vert|frag|comp)$"],
				];
	return languages.map(([language, printed]: [string, string]): BuildNode => {
		const run = command(
			["bash", "-c", VALIDATES, "validate"],
			`the ${language} validator accepts every printed stage`,
			[path("scripts")],
		);
		const _work = run.addPrefixedOutputDirectoryArg("", "work");
		run.addFileArg(stages);
		run.addFileArg(path(`scripts/validate${language}.sh`));
		run.addArgs([printed]);
		return run;
	});
}

const PROBES =
	'folder=$1 validate=$2 index=$3; shift 3; rm -rf "$folder"; for f in "$@"; do ' +
	'"$index" "--module=$f" > /dev/null || { echo "$f failed"; exit 1; }; done; sh "$validate" "$folder"';
const testHelpers = glob("src/test/*.ms").filter(
	(file: LazyPath): boolean => !file.sub.endsWith("Check.ms"),
);

// The shader checks print into `folder` themselves or through a helper beside them.
function probed(language: string, folder: string): BuildNode {
	const run = command(
		["bash", "-c", PROBES, "probes", folder, path(`scripts/validate${language}.sh`)],
		`the ${language} validator accepts what the shader checks print`,
	);
	run.addArtifactArg(
		testExecutable({ maxRss: 8e9, entry: index, args: [ownCache("modules-off")] }),
	);
	const printers = testHelpers
		.filter((file: LazyPath): boolean => text(file).includes(folder))
		.map((file: LazyPath): string => `"./${basename(file.sub).replace(".ms", "")}"`);
	const names = [folder, ...printers];
	for (const file of testFiles) {
		const source = text(file);
		if (names.some((name: string): boolean => source.includes(name))) {
			run.addArgs([file.resolved()]);
		}
	}
	return run;
}

const probes =
	hostOs == "macos"
		? [probed("Msl", "out/mslProbe")]
		: hostOs == "linux"
			? [probed("Spirv", "out/spirvProbe")]
			: [];

// HLSL needs no pass of its own: `shaders` gives fxc each printed text that src/shader/dxbc holds no blob for.
export const validators = step({
	description: "each language's own compiler accepts the printed shaders; it must be installed",
	inputs: hostOs == "windows" ? [shaders] : [...printedStages(), ...probes],
});

const LITERALS = "find src tests -name '*.ms' -print0 | xargs -0 awk -f \"$1\"";
const ESCAPES =
	'found=$(grep -n -F -f "$1" scripts/*.sh); [ -z "$found" ] || ' +
	'{ echo "$found"; echo "a literal backslash-n where a line continuation belongs"; exit 1; }';

export const records = step({
	description: "what the documents claim against the code, and the shape of the sources",
	inputs: [
		runArtifact(executable({ entry: path("tests/record/check.ms") }), [], {
			inputs: [path("docs"), path("tests"), path("src")],
			expectExitCode: 0,
			description: "the record agrees with the code",
		}),
		command(
			["bash", "-c", LITERALS, "literals", path("scripts/stringLiterals.awk")],
			"every string literal closes on its line, with no raw tab or CR",
			[path("src"), path("tests")],
		),
		command(
			["bash", "-c", ESCAPES, "escapes", path("scripts/scriptEscapes.txt")],
			"no script holds a literal backslash-n for a line continuation",
			[path("scripts")],
		),
	],
});

export const budgets = step({
	description:
		"what void2d costs: bench counters, allocations, modules left out and the wasm record",
	inputs: [
		...benchCounters(evidence, screen),
		...allocations(evidence),
		modulesOff(evidence),
		command(
			["sh", path("scripts/wasmBudget.test.sh"), "--record"],
			"the recorded wasm budgets are well formed; scripts/experiment-modulesWeb.sh measures them",
			[path("scripts"), path("tests/bench")],
		),
	],
});

export const jsSizes = step({
	description: "the size of the JavaScript bundles, against tests/bench/jsBudget.txt",
	inputs: [
		command(
			["sh", path("scripts/jsBudget.sh")],
			"the JS bundles stay inside tests/bench/jsBudget.txt",
			[path("scripts"), ...evidence],
		),
	],
});

// The suites share out/golden, so one command runs them in turn, and the last one's pictures stay.
const JUDGE_EACH =
	'judge=$1 bad=0; shift; for rule in "$@"; do bash "$judge" $rule || bad=1; done; exit $bad';

function goldenSuites(rules: string[]): BuildNode {
	const argv: Arg[] = xvfb === "" ? [] : [xvfb, "-a", "-s", XVFB_SCREEN];
	for (const word of ["bash", "-c", JUDGE_EACH, "goldens"]) {
		argv.push(word);
	}
	argv.push(path("scripts/goldenJudge.sh"));
	for (const rule of rules) {
		argv.push(rule);
	}
	const run = command(argv, `golden scenes: ${rules.join(", ")}`, [
		path("scripts"),
		path("docs"),
		...evidence,
	]);
	for (const node of display) {
		run.deps.push(node);
	}
	return run;
}

// The @cpu budgets of tests/PENDING.md were recorded on x86_64 Linux.
const cpuGoldens =
	hostOs == "linux"
		? [
				command(
					["sh", path("scripts/golden.sh"), "--backend", "cpu"],
					"golden scenes: a CPU build (-d:voidCpu)",
					[path("scripts"), ...evidence],
				),
			]
		: [];

const NATIVE = hostOs == "windows" ? "d3d12" : hostOs == "macos" ? "metal" : "gl";
export const goldens = step({
	description: "every golden scene on this system's backend, with every module and with none",
	inputs: [
		goldenSuites([
			`bare ${NATIVE}`,
			hostOs == "windows" ? "exact d3d12" : `bound ${NATIVE}`,
		]),
		...cpuGoldens,
	],
});

const IOS_SAMPLES =
	'log=$(bash scripts/iosDevice.sh samples "${VOID_IOS_DEVICE:-auto}" 2>&1); echo "$log"; ' +
	'for n in 1 2 4 8; do line=$(grep "^$n: " <<< "$log"); case "$line" in *"PASS view samples"*) ;; ' +
	'"8: "*"sampleCount \'8\' is not supported"*) ;; *) echo "$n samples: ${line:-no result}"; exit 1 ;; esac; done';

function onPhone(argv: Arg[], what: string): BuildNode {
	const run = command(argv, what, [path("scripts"), ...evidence]);
	run.hasSideEffects = true;
	return run;
}

export const ios = step({
	description: "the golden scenes and sample counts on an attached, unlocked iPhone or iPad",
	inputs: [
		onPhone(
			["bash", path("scripts/goldenJudge.sh"), "bound", "ios"],
			"golden scenes on the device",
		),
		onPhone(["bash", "-c", IOS_SAMPLES], "a host view at 1, 2, 4 and 8 samples on the device"),
	],
});

const SAYS_PASS =
	'out=$(sh "$1" 2>&1); code=$?; echo "$out"; [ $code -eq 0 ] && grep -q "^PASS" <<< "$out" && ' +
	'! grep -qE "^(FAIL|SKIP)" <<< "$out"';

function browserGoldens(inputs: LazyPath[]): BuildNode[] {
	if (hostOs != "macos") {
		return [fail("the browser's scenes are held to budgets of the Apple GPU; run web on a Mac")];
	}
	return ["webgl2", "webgpu"].map(
		(api: string): BuildNode =>
			command(
				["bash", path("scripts/goldenJudge.sh"), "bound", api],
				`golden scenes on ${api}`,
				inputs,
			),
	);
}

function webChecks(): BuildNode[] {
	const inputs = [path("scripts"), path("web"), ...evidence];
	const demoFor = (backends: string, what: string): Command =>
		command(
			["env", `VOID_WEB_BACKENDS=${backends}`, "sh", path("scripts/build-web.sh")],
			`build the demo for both web backends, ${what}`,
			inputs,
		);
	const built = demoFor("wgpu gl", "in wasm");
	const pages = ["web-liveness", "webViews"].map((name: string): BuildNode => {
		const run = command(
			["bash", "-c", SAYS_PASS, "page", path(`scripts/${name}.sh`)],
			`${name} in headless Chrome`,
			inputs,
		);
		run.deps.push(built);
		return run;
	});
	const readbacks = command(
		["bash", "-c", SAYS_PASS, "page", path("scripts/web3d.sh")],
		"the readback checks of void3d and particles in headless Chrome, on WebGL2 and WebGPU",
		inputs,
	);
	const store = command(
		["node", "--test", path("scripts/pageStore.test.mjs")],
		"the loader keeps files between visits and reads them back with the server gone",
		inputs,
	);
	store.deps.push(built);
	const packaging = command(
		["node", "--test", path("scripts/asset.test.mjs")],
		"the files asset() names ship beside a native, a wasm and a JavaScript program",
		inputs,
	);
	const setup = command(
		["sh", path("scripts/buildWeb.test.sh")],
		"build-web.sh asks for emscripten only where wasm is built, and for its pinned version",
		inputs,
	);
	const driver = command(
		["node", "--test", path("scripts/devtools.test.mjs")],
		"each page check drives a browser of its own and ends when that browser does",
		inputs,
	);
	return [
		driver,
		packaging,
		setup,
		...browserGoldens(inputs),
		demoFor("js-wgpu js-gl", "in JavaScript"),
		...pages,
		readbacks,
		store,
	];
}

export const web = step({
	description:
		"both web backends built and seen in headless Chrome; needs a Mac with emsdk and Chrome",
	inputs: webChecks(),
});

export const gate2d = step({
	description:
		"what a change to void2d, the door, a backend or the host is checked by beside the gate",
	inputs: [
		integration,
		demo,
		devices,
		stops2d,
		refusals,
		pictures,
		validators,
		records,
		budgets,
		jsSizes,
		goldens,
	],
});

export const gate3d = step({
	description: "what a change that reaches void3d is checked by beside the gate",
	inputs: [
		readback,
		captures3d,
		rules3d,
		columns3d,
		entries,
		layers,
		stops3d,
		oracles3d,
		allocation3d,
	],
});

const gateChecks = [
	compiler,
	elsewhere,
	tests,
	dummy,
	cpu,
	shaders,
	backends,
	js,
	raiser,
	isolated,
	contracts,
	loader,
];
const cachesRemovedOnceGreen = removeDirTree(path("out/gate-cache"));
for (const check of gateChecks) {
	cachesRemovedOnceGreen.deps.push(check);
}

export const gate =
	chosenTests.length > 0
		? step({
				description: "the chosen test files",
				inputs: testFiles
					.filter((file: LazyPath): boolean =>
						chosenTests.some((name: string): boolean => file.sub.endsWith(name)),
					)
					.map((file: LazyPath): BuildNode => ran(file, [], file.sub)),
			})
		: step({
				description: "Void's gate",
				inputs: [...gateChecks, cachesRemovedOnceGreen],
			});
