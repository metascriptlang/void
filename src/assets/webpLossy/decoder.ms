// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { zeros32, zeros8 } from "../stbCommon";
import { BitReader } from "./boolReader";
import { WORK_SIZE } from "./samples";

export const SEGMENTS: int32 = 4;

// The order the probabilities of BMODES_PROBA have. A macroblock takes one of the first four.
export enum Prediction {
	Dc,
	TrueMotion,
	Vertical,
	Horizontal,
	RightDown,
	VerticalRight,
	LeftDown,
	VerticalLeft,
	HorizontalDown,
	HorizontalUp,
}

export const PROBAS: int32 = 11;
export const BAND_PROBAS: int32 = 3 * PROBAS;
export const TYPE_PROBAS: int32 = 8 * BAND_PROBAS;

function predictions(count: int32): Prediction[] {
	const modes: Prediction[] = new Array<Prediction>(count);
	for (let i: int32 = 0; i < count; i++) { modes[i] = Prediction.Dc; }
	return modes;
}

export class FrameDecoder {
	bytes: uint8[];
	width: int32;
	height: int32;
	mbW: int32;
	mbH: int32;
	modes: BitReader;
	parts: BitReader[] = [];

	useSegment: boolean = false;
	updateMap: boolean = false;
	absoluteDelta: boolean = true;
	quantizer: int32[] = zeros32(SEGMENTS);
	filterStrength: int32[] = zeros32(SEGMENTS);
	segmentProbas: uint8[] = [255, 255, 255];

	simpleFilter: boolean = false;
	filterLevel: int32 = 0;
	filterSharpness: int32 = 0;
	useLfDelta: boolean = false;
	refLfDelta: int32[] = zeros32(4);
	modeLfDelta: int32[] = zeros32(4);

	// y1 dc, y1 ac, y2 dc, y2 ac, uv dc, uv ac for each segment.
	quant: int32[] = zeros32(6 * SEGMENTS);
	probas: uint8[] = zeros8(4 * TYPE_PROBAS);
	useSkipProba: boolean = false;
	skipProba: uint8 = 0;

	// By segment * 2 + (1 when the macroblock is predicted in 4x4 blocks).
	strengthLimit: int32[] = zeros32(2 * SEGMENTS);
	strengthInner: int32[] = zeros32(2 * SEGMENTS);
	strengthHev: int32[] = zeros32(2 * SEGMENTS);

	topModes: Prediction[];
	leftModes: Prediction[] = predictions(4);
	segment: int32[];
	skip: boolean[];
	isI4x4: boolean[];
	lumaModes: Prediction[];
	chromaMode: Prediction[];

	topNz: int32[];
	topNzDc: int32[];
	leftNz: int32 = 0;
	leftNzDc: int32 = 0;
	coeffs: int32[] = zeros32(384);
	dc: int32[] = zeros32(16);
	whtScratch: int32[] = zeros32(16);
	nonZeroY: uint32 = 0;
	nonZeroUv: uint32 = 0;

	limit: int32[];
	innerLimit: int32[];
	hevThreshold: int32[];
	filterInner: boolean[];

	work: uint8[] = zeros8(WORK_SIZE);
	topY: uint8[];
	topU: uint8[];
	topV: uint8[];
	strideY: int32;
	strideUv: int32;
	planeY: uint8[];
	planeU: uint8[];
	planeV: uint8[];

	constructor(bytes: uint8[], modes: BitReader, width: int32, height: int32) {
		const mbW = (width + 15) >> 4;
		const mbH = (height + 15) >> 4;
		this.bytes = bytes;
		this.modes = modes;
		this.width = width;
		this.height = height;
		this.mbW = mbW;
		this.mbH = mbH;
		this.topModes = predictions(4 * mbW);
		this.segment = zeros32(mbW);
		this.skip = new Array<boolean>(mbW);
		this.isI4x4 = new Array<boolean>(mbW);
		this.lumaModes = predictions(16 * mbW);
		this.chromaMode = predictions(mbW);
		this.topNz = zeros32(mbW);
		this.topNzDc = zeros32(mbW);
		this.limit = zeros32(mbW);
		this.innerLimit = zeros32(mbW);
		this.hevThreshold = zeros32(mbW);
		this.filterInner = new Array<boolean>(mbW);
		this.topY = zeros8(16 * mbW);
		this.topU = zeros8(8 * mbW);
		this.topV = zeros8(8 * mbW);
		this.strideY = 16 * mbW;
		this.strideUv = 8 * mbW;
		this.planeY = new Array<uint8>(256 * mbW * mbH);
		this.planeU = new Array<uint8>(64 * mbW * mbH);
		this.planeV = new Array<uint8>(64 * mbW * mbH);
	}
}
