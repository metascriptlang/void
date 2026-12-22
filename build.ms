import {
	Arg, BuildNode, LazyPath, describe, glob, mscExe, option, path, project, step, systemCommand, test,
} from "std/build";
import { readFile } from "std/fs";
import { basename, dirname } from "std/fs/path";

project({
	entry: "./src/examples/main2d.ms",
	fmt: {
		printWidth: 100,
		tabWidth: 4,
		useTabs: true,
	},
	deps: {
		"pulse": "file:../pulse",
	},
	package: {
		name: "@metascript/void",
		version: "0.0.4",
		description: "WebGPU game engine for MetaScript",
		license: "MIT",
		files: ["src/**/*.ms", "src/**/*.wms"],
	},
});

const chosenTests = option("tests",
	"only these test files, one -Dtests= each (the gate runs every one by default)", [] as string[]);

const SHARDS = 6;
const MODULES = [
	"voidProfiler", "voidShaper", "voidSdfText", "voidColourEmoji", "voidSvg", "voidSprites",
	"voidTextOutline", "voidCff",
].map((name: string): string => `-d:${name}`);
const DUMMY = "-d:voidDummy";
const BACKENDS: string[][] = [
	["--os=windows"], ["--os=windows", "-d:voidGlCore"], ["--os=windows", "-d:voidVulkan"],
	["--os=linux"], ["--os=linux", "-d:voidVulkan"],
	["--os=android"], ["--os=android", "-d:voidVulkan"],
	["--os=macos"], ["--os=ios"],
	["--os=emcc", "-d:webgpu"], ["--os=emcc", "-d:webgl2"],
	[DUMMY],
];

const std = path(`${dirname(dirname(mscExe()))}/std`);
const sources = [path("src"), path("../pulse"), path("../yoga"), std];
const index = path("src/test/index.ms");

function ran(entry: LazyPath, args: string[], what: string): BuildNode {
	const t = test({ entry, args });
	t.describe(`test ${what}`);
	return t;
}

function indexShards(args: string[], what: string): BuildNode[] {
	const nodes: BuildNode[] = [];
	for (let i = 0; i < SHARDS; i++) {
		nodes.push(ran(index, [`--tests-shard=${i}/${SHARDS}`, ...args], `index ${i + 1}/${SHARDS}, ${what}`));
	}
	return nodes;
}

function text(file: LazyPath): string {
	const read = readFile(file.resolved());
	if (!read.ok) { throw new Error(`cannot read ${file.sub}`); }
	return read.value;
}

const testFiles = glob("src/test/*Check.ms");
// A test only the dummy device runs sits in a `when (voidDummy)` block of its file.
const dummyFiles = testFiles.filter((file: LazyPath): boolean =>
	text(file).split("\n").some((line: string): boolean =>
		line.startsWith("when (") && line.includes("voidDummy") && !line.includes("!voidDummy")));
const unknown = chosenTests.filter((name: string): boolean =>
	!testFiles.some((file: LazyPath): boolean => file.sub.endsWith(name)));
if (unknown.length > 0) {
	throw new Error(`-Dtests names no file of src/test/*Check.ms: ${unknown.join(", ")}`);
}

export const tests = step({
	description: "the test index, every module off and every module on",
	inputs: [...indexShards([], "modules off"), ...indexShards(MODULES, "modules on")],
});

const indexed = text(index);
const inIndex = (file: LazyPath): boolean => indexed.includes(`"./${basename(file.sub).replace(".ms", "")}"`);
export const dummy = step({
	description: "the test files with a dummy-device block, on that device",
	inputs: [
		ran(index, [DUMMY, ...dummyFiles.filter(inIndex)
			.map((file: LazyPath): string => `--tests-filter=${file.sub} >`)], "index, dummy device"),
		...dummyFiles.filter((file: LazyPath): boolean => !inIndex(file))
			.map((file: LazyPath): BuildNode => ran(file, [DUMMY], `${file.sub}, dummy device`)),
	],
});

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
		for (const flag of target) { argv.push(flag); }
		argv.push(path("tests/integration/backendContract.ms"));
		return systemCommand(argv, {
			inputs: sources,
			expectExitCode: 0,
			description: `check ${target.join(" ")}`,
		});
	}),
});

export const gate = chosenTests.length > 0
	? step({
		description: "the chosen test files",
		inputs: testFiles
			.filter((file: LazyPath): boolean => chosenTests.some((name: string): boolean => file.sub.endsWith(name)))
			.map((file: LazyPath): BuildNode => ran(file, [], file.sub)),
	})
	: step({ description: "Void's gate", inputs: [tests, dummy, shaders, backends] });
