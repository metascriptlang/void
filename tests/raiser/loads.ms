// A Raiser guest reads its files through std/fs, also in a page, where the Alloium editor runs one: the
// page's own fetches and decoders belong to a built page.
// Run: msc run --target=raiser [--os=emcc] tests/raiser/loads.ms
import { Buffer } from "std/core/buffer";
import { asset } from "../../src/loader/asset";
import { createObjectURL, loadFile, revokeObjectURL } from "../../src/loader/file";
import { useHttpFiles } from "../../src/loader/http";
import { LoadEntry, LoadState } from "../../src/loader/load";
import { loadImage } from "../../src/assets/imageLoad";
import { loadGltfFile } from "../../src/void3d/gltfLoad";
import { loadModelFile } from "../../src/void3d/modelLoad";

const MATERIALS = "tests/fixtures/obj/crate.mtl";
const wrong: string[] = [];

async function settled(entry: LoadEntry): Promise<void> {
	try { await entry.loaded; } catch (_e) {}
}

async function expectBytes(url: string, count: int32): Promise<void> {
	const entry = loadFile(url);
	await settled(entry);
	if (entry.loadState() != LoadState.Ready || entry.bytes().length != count) {
		wrong.push(`${url}: ${entry.error} ${entry.bytes().length}`);
	}
	entry.letGo();
}

useHttpFiles();
await expectBytes(MATERIALS, 87);
await expectBytes(asset("../fixtures/obj/crate.mtl"), 87);
await expectBytes("data:text/plain;base64,aGVsbG8=", 5);
const held = createObjectURL(Buffer.from([1, 2, 3]));
await expectBytes(held, 3);
revokeObjectURL(held);

const missing = loadFile("no/such.txt");
await settled(missing);
if (missing.loadState() != LoadState.Failed) { wrong.push("a missing file did not fail"); }
missing.letGo();

const photo = loadImage("tests/fixtures/jpeg/phoneOnSide.jpg");
await settled(photo);
if (photo.loadState() != LoadState.Ready || photo.pixels.length == 0) { wrong.push(`photo: ${photo.error}`); }
photo.letGo();

for (const gone of [loadGltfFile("no/such.gltf"), loadModelFile("no/such.obj")]) {
	await settled(gone);
	if (gone.loadState() != LoadState.Failed) { wrong.push(`${gone.url} did not fail`); }
	gone.letGo();
}

console.log(wrong.length == 0 ? "ok" : wrong.join("\n"));
