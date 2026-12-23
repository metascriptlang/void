import { FontId } from "../textStyle";
import { osOpens } from "./faces";
import { PRIMARY_SLOT, fallbackOf, fallbackUsable } from "./fallbacks";
import { coversAtPath, drawableAt, presentationOfPath } from "./files";
import { askedStyle, askedWeight } from "./registry";
import { forgetResolutions } from "./resolutions";
import { FaceCandidate, FaceResolver, FontStyle, Presentation } from "./types";

const NO_DISCOVERY: int32 = -1;

let faceResolver: FaceResolver | null = null;
let discovered: Map<uint64, int32> = new Map<uint64, int32>();
let discoveries: Vec<FaceCandidate> = [];
let discoveryAsks: int32 = 0;

export function setFaceResolver(resolver: FaceResolver | null): void {
	faceResolver = resolver;
	discovered = new Map<uint64, int32>();
	discoveries = [];
	forgetResolutions();
}

export function faceDiscoveryAsks(): int32 {
	return discoveryAsks;
}

function answersFor(path: string, index: int32, codepoint: int32, want: Presentation): boolean {
	return drawableAt(path, index) && coversAtPath(path, index, codepoint) &&
		presentationOfPath(path, index) == want && osOpens(path, index);
}

function discoveredFace(font: FontId, codepoint: int32, want: Presentation): int32 {
	const resolver = faceResolver;
	if (resolver === null) { return NO_DISCOVERY; }
	const weight: int32 = askedWeight(font);
	const style: FontStyle = askedStyle(font);
	const key: uint64 = ((weight as uint64) << 32) | (((style as int32) as uint64) << 28) |
		(((want as int32) as uint64) << 24) | (codepoint as uint64);
	const hit = discovered.get(key);
	if (hit !== null) { return hit; }
	discoveryAsks = discoveryAsks + 1;
	const candidates = resolver({ codepoint, presentation: want, weight, style });
	let chosen: int32 = NO_DISCOVERY;
	for (let i: int32 = 0; i < (candidates.length as int32); i++) {
		const path: string = candidates[i].path;
		const index: int32 = candidates[i].index;
		if (answersFor(path, index, codepoint, want)) {
			discoveries.push({ path, index });
			chosen = (discoveries.length as int32) - 1;
			break;
		}
	}
	discovered.set(key, chosen);
	return chosen;
}

export function discoveredSlot(font: FontId, codepoint: int32, want: Presentation): int32 {
	const found: int32 = discoveredFace(font, codepoint, want);
	if (found == NO_DISCOVERY) { return PRIMARY_SLOT; }
	const slot = fallbackOf(font, discoveries[found].path, discoveries[found].index);
	return fallbackUsable(slot) ? slot : PRIMARY_SLOT;
}
