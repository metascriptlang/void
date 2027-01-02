import { sha256 } from "std/crypto/sha256";
import { writeFileBytes } from "std/fs";
import { execFileResult } from "std/process";
import { StageBlob, claimScratch, heldBlob, howItFailed, publishBlob } from "./cacheScratch";

// A stage's zstd frame by the hash of its bytes, held in `cache` or `fresh`, else made by this
// host's zstd. A held frame is taken as it is, so which zstd a host has changes no file.
export function zstdStage(cache: string, fresh: string, plain: Readonly<Span<uint8>>): StageBlob {
	const stage = heldBlob(sha256(plain).toHex(), ".zst", [cache, fresh]);
	if (stage.path != "") { return stage; }
	const asked = execFileResult("zstd", ["--version"]);
	if (!asked.started) {
		stage.missing = "zstd";
		return stage;
	}
	const scratch = claimScratch(fresh, stage.key);
	const source = scratch + "/stage.bin";
	if (scratch == "" || !writeFileBytes(source, plain).ok) {
		stage.error = "cannot write a stage's bytes under " + fresh;
		return stage;
	}
	const partial = scratch + "/stage.zst";
	const failed = howItFailed(
		execFileResult("zstd", ["-19", "--no-check", "-q", "-o", partial, source]),
	);
	if (failed != "") {
		stage.error = "zstd refused " + source + ": " + failed;
		return stage;
	}
	publishBlob(stage, scratch, partial, fresh + "/" + stage.key + ".zst");
	return stage;
}
