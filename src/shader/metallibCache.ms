import { sha256 } from "std/crypto/sha256";
import { removeAll, writeFile } from "std/fs";
import { execFileResult } from "std/process";
import {
	StageBlob,
	claimScratch,
	heldBlob,
	howItFailed,
	keepRefused,
	publishBlob,
} from "./cacheScratch";

// What each Metal language compiles with: the SDK, MSL 2.4 and the OS it starts on (iOS 15.0 as in
// scripts/iosDevice.sh, macOS 12.0; the printed stages compile down to MSL 2.2) and relaxed math,
// Dawn's default (the person, 2026-12-13). A blob built for a newer OS or MSL than the device
// has fails newLibraryWithData.
export function metalFlags(language: string): string[] {
	if (language == "metal_macos") {
		return ["macosx", "-std=macos-metal2.4", "-mmacosx-version-min=12.0",
			"-fmetal-math-mode=relaxed"];
	}
	if (language == "metal_ios") {
		return ["iphoneos", "-std=ios-metal2.4", "-miphoneos-version-min=15.0",
			"-fmetal-math-mode=relaxed"];
	}
	if (language == "spirv" || language == "wgsl" || language == "glsl300es" ||
		language == "glsl430" || language == "hlsl5") {
		return [];
	}
	console.error("no Metal flags decision for " + language);
	unreachable;
}

// Arrays, not a Map, until card 2026-10-22-macro-extension-call-on-class-field lands.
const SDKS_ASKED: string[] = [];
const SDKS_FOUND: boolean[] = [];

function hasMetalSdk(sdk: string): boolean {
	const asked = SDKS_ASKED.indexOf(sdk);
	if (asked >= 0) { return SDKS_FOUND[asked]; }
	const run = execFileResult("xcrun", ["-sdk", sdk, "-f", "metal"]);
	const found = run.started && run.exitCode == 0;
	SDKS_ASKED.push(sdk);
	SDKS_FOUND.push(found);
	return found;
}

function xcrunMetal(sdk: string, args: string[]): string {
	const failed = howItFailed(execFileResult("xcrun", ["-sdk", sdk].concat(args)));
	return failed == "" ? "" : "xcrun " + args.join(" ") + " refused: " + failed;
}

export function metallibKey(language: string, entry: string, code: string): string {
	return sha256((metalFlags(language).join(" ") + " " + entry + "\n" + code).asBytes()).toHex();
}

export function metallibStage(
	cache: string,
	fresh: string,
	language: string,
	entry: string,
	code: string,
): StageBlob {
	const flags = metalFlags(language);
	const sdk = flags[0];
	const key = metallibKey(language, entry, code);
	const stage = heldBlob(key, ".metallib", [cache, fresh]);
	if (stage.path != "") { return stage; }
	if (!hasMetalSdk(sdk)) {
		stage.missing = "xcrun -sdk " + sdk + " metal";
		return stage;
	}
	const scratch = claimScratch(fresh, key);
	const source = scratch + "/stage.metal";
	const air = scratch + "/stage.air";
	if (scratch == "" || !writeFile(source, code).ok) {
		stage.error = "cannot write a stage's source under " + fresh;
		return stage;
	}
	const compile = xcrunMetal(sdk,
		["metal", "-c"].concat(flags.slice(1)).concat(["-o", air, source]));
	if (compile != "") {
		stage.error = keepRefused(scratch, source, fresh + "/" + key + ".metal",
			compile + " (" + source + ")");
		return stage;
	}
	const partial = scratch + "/stage.metallib";
	const link = xcrunMetal(sdk, ["metallib", air, "-o", partial]);
	if (link != "") {
		stage.error = link;
		const _scratch = removeAll(scratch);
		return stage;
	}
	publishBlob(stage, scratch, partial, fresh + "/" + key + ".metallib");
	return stage;
}
