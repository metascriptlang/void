// The program of a page's Worker that decodes the pictures pictureWorkers.ms sends, with the codecs that
// page turned on.

import { wireWrite } from "../loader/wire";
import { answerWriter, askedPart, sendAnswer } from "../loader/workerServe";
import { voidAskedNumber, voidServe } from "../loader/workerServe.h";
import { exrDecoder } from "./exrDecoder";
import { Ktx2Codecs } from "./ktx2";
import { PictureAnswer, keptOf } from "./pictureDecode";

let codecs: string = "";

when (voidPictureBasis) {
	import { basisCodecs } from "./basis";
	codecs += "pictureWorker.ms -d:voidPictureBasis\n";
	function ktx2(): Ktx2Codecs | null {
		return basisCodecs({ bc7: voidAskedNumber(2) != 0.0, astc4x4: voidAskedNumber(3) != 0.0, etc2: voidAskedNumber(4) != 0.0 });
	}
} else {
	function ktx2(): Ktx2Codecs | null { return null; }
}
when (voidPictureExr) {
	import { useExr } from "./exr";
	codecs += "pictureWorker.ms -d:voidPictureExr\n";
	useExr();
}

// Sent: the longest the picture is wanted, across and down, the blocks the device samples, whether it covers
// that size, and the file.
@exportName("voidWork")
export function work(): void {
	const read = keptOf(askedPart(0), {
		maxWidth: voidAskedNumber(0) as int32, maxHeight: voidAskedNumber(1) as int32, cover: voidAskedNumber(5) != 0.0,
		exr: exrDecoder(), ktx2: ktx2(),
	});
	const done: PictureAnswer = read.ok ? { why: "", image: read.value } : { why: read.error, image: null };
	const out = answerWriter();
	wireWrite(out, done);
	sendAnswer(out);
}

voidServe(codecs);
