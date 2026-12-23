import { sha256 } from "std/crypto/sha256";
import { exists, readDir, writeFile } from "std/fs";
import { execFileResult } from "std/process";
import {
	StageBlob,
	claimScratch,
	heldBlob,
	howItFailed,
	keepRefused,
	publishBlob,
} from "./cacheScratch";

// The flags dx12ShaderCompile in src/webgpu/d3d12/d3d12.c passes D3DCompile, in fxc's spelling;
// keep them in step.
function fxcFlags(): string[] { return ["-Zpc", "-O3"]; }

export function dxbcKey(profile: string, entry: string, code: string): string {
	const keyed = profile + " " + entry + " " + fxcFlags().join(" ") + "\n" + code;
	return sha256(keyed.asBytes()).toHex();
}

export function dxbcStage(
	cache: string,
	fresh: string,
	fxc: string,
	profile: string,
	entry: string,
	code: string,
): StageBlob {
	const stage = heldBlob(dxbcKey(profile, entry, code), ".dxbc", [cache, fresh]);
	if (stage.path != "") { return stage; }
	if (fxc == "") {
		stage.missing = "fxc";
		return stage;
	}
	const scratch = claimScratch(fresh, stage.key);
	const source = scratch + "/stage.hlsl";
	if (scratch == "" || !writeFile(source, code).ok) {
		stage.error = "cannot write a stage's source under " + fresh;
		return stage;
	}
	const partial = scratch + "/stage.dxbc";
	const run = execFileResult(
		fxc,
		["-nologo", "-T", profile, "-E", entry].concat(fxcFlags()).concat(["-Fo", partial, source]),
	);
	const failed = howItFailed(run);
	if (failed != "") {
		stage.error = keepRefused(scratch, source, fresh + "/" + stage.key + ".hlsl",
			"fxc " + profile + " refused " + source + ": " + failed);
		return stage;
	}
	publishBlob(stage, scratch, partial, fresh + "/" + stage.key + ".dxbc");
	return stage;
}

function versionKey(version: string): string {
	let key = "";
	for (const part of version.split(".")) { key += "0000000000".slice(part.length) + part + "."; }
	return key;
}

// The path `-d:fxc=` names, else the newest Windows Kit's; empty when this host has none. $FXC and
// PATH wait on card 2026-10-26-macro-vm-extern-env-process, because a macro cannot read them.
export function findFxc(named: string): string {
	if (named != "") { return exists(named) ? named : ""; }
	const kits = "C:/Program Files (x86)/Windows Kits/10/bin";
	if (!exists(kits)) { return ""; }
	let best = "";
	let bestKey = "";
	for (const entry of readDir(kits)) {
		const version = entry.replace("/", "");
		const candidate = kits + "/" + version + "/x64/fxc.exe";
		if (versionKey(version) > bestKey && exists(candidate)) {
			best = candidate;
			bestKey = versionKey(version);
		}
	}
	return best;
}
