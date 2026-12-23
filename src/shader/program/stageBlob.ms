import { readPublished } from "../cacheScratch";
import { bytesBase64 } from "../descriptor/base64";
import { dxbcStage } from "../dxbcCache";
import { metalFlags, metallibStage } from "../metallibCache";

class StageBlob {
	path: string = "";
	missing: string = "";
	error: string = "";
}

function dxbcProfile(stage: string): string {
	if (stage == "vertex") { return "vs_5_0"; }
	if (stage == "fragment") { return "ps_5_0"; }
	if (stage == "compute") { return "cs_5_0"; }
	console.error("no DXBC profile for the " + stage + " stage");
	unreachable;
}

// The tracked blobs sit in shaders/ and the ones a build compiles in out/shaders/, both under the
// directory msc runs in; an empty path with an empty `missing` is a language with no bytecode.
export function stageBlob(
	language: string,
	stage: string,
	code: string,
	entry: string,
	fxc: string,
): StageBlob {
	const blob = new StageBlob();
	if (language == "hlsl5") {
		const found = dxbcStage("shaders/dxbc", "out/shaders/dxbc",
			fxc, dxbcProfile(stage), entry, code);
		blob.path = found.path;
		blob.error = found.error;
		if (found.path == "" && found.error == "") { blob.missing = "fxc"; }
	} else if (metalFlags(language).length > 0) {
		const found = metallibStage("shaders/metallib", "out/shaders/metallib", language, entry,
			code);
		blob.path = found.path;
		blob.error = found.error;
		blob.missing = found.missing;
	}
	return blob;
}

export function blobBase64(blob: StageBlob, stage: string): Result<string, string> {
	if (blob.error != "") { return Result.err(blob.error); }
	if (blob.path == "") { return Result.ok(""); }
	const bytes = readPublished(blob.path);
	if (!bytes.ok) {
		return Result.err(stage + " bytecode " + blob.path + " did not read: " +
			bytes.error.message);
	}
	return Result.ok(bytesBase64(bytes.value));
}
