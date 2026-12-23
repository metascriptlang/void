// The page's half of decoding, beside the frame, the pictures no browser decodes: Basis Universal,
// Zstandard, OpenEXR and Radiance go to a Worker that runs pictureWorker.ms (three.js KTX2Loader.js:512
// @61de141 and Babylon khronosTextureContainer2.ts @dafb8b0 do so for Basis Universal).

import { asset } from "../loader/asset";
import { resolvedUrl } from "../loader/file";
import { addNumber, openJob, sendJob } from "../loader/workers";
import { DecodeAsked, decodePicturesWith } from "./pictureDecode";
import { voidImageBlocksAdd } from "./imageLoad.h";

let codecs: string = "";

// `codec` says "pictureWorker.ms -d:<the define it is built with>", as gltfPackedView.ms does of a glTF's.
export function decodeBesideFrame(codec: string): void {
	if (!codecs.includes(codec)) { codecs += codec + "\n"; }
	decodePicturesWith(openPicture);
}

function flag(on: boolean): float64 { return on ? 1.0 : 0.0; }

function openPicture(image: int32, asked: Readonly<DecodeAsked>): int32 {
	const job = openJob(resolvedUrl(asset("./pictureWorker.ms")), "pictures no browser decodes", codecs);
	addNumber(job, asked.maxWidth as float64);
	addNumber(job, asked.maxHeight as float64);
	const ktx2 = asked.ktx2;
	addNumber(job, flag(ktx2 !== null && ktx2.targets.bc7));
	addNumber(job, flag(ktx2 !== null && ktx2.targets.astc4x4));
	addNumber(job, flag(ktx2 !== null && ktx2.targets.etc2));
	addNumber(job, flag(asked.cover));
	voidImageBlocksAdd(image, job);
	sendJob(job);
	return job;
}
