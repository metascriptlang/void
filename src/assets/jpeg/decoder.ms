import { StbContext, zeros16, zeros32, zeros8, zerosU32 } from "../stbCommon";

export const FAST_BITS: int32 = 9;
export const FAST_SIZE: int32 = 512;
export const MARKER_NONE: int32 = 0xFF;

export const DEZIGZAG: readonly int32[] = [
	0, 1, 8, 16, 9, 2, 3, 10,
	17, 24, 32, 25, 18, 11, 4, 5,
	12, 19, 26, 33, 40, 48, 41, 34,
	27, 20, 13, 6, 7, 14, 21, 28,
	35, 42, 49, 56, 57, 50, 43, 36,
	29, 22, 15, 23, 30, 37, 44, 51,
	58, 59, 52, 45, 38, 31, 39, 46,
	53, 60, 61, 54, 47, 55, 62, 63,
	63, 63, 63, 63, 63, 63, 63, 63,
	63, 63, 63, 63, 63, 63, 63,
];

export class Huffman {
	fast: uint8[] = zeros8(FAST_SIZE);
	code: uint16[] = zeros16(256);
	values: uint8[] = zeros8(256);
	size: uint8[] = zeros8(257);
	maxcode: uint32[] = zerosU32(18);
	delta: int32[] = zeros32(17);
}

export class Component {
	id: int32 = 0;
	h: int32 = 0;
	v: int32 = 0;
	tq: int32 = 0;
	hd: int32 = 0;
	ha: int32 = 0;
	dcPred: int32 = 0;
	x: int32 = 0;
	y: int32 = 0;
	w2: int32 = 0;
	h2: int32 = 0;
	data: uint8[] = [];
	coeff: int32[] = [];
	coeffW: int32 = 0;
	coeffH: int32 = 0;
	linebuf: uint8[] = [];
}

export class JpegDecoder extends StbContext {
	maxSide: int32;
	imgX: int32 = 0;
	imgY: int32 = 0;
	imgN: int32 = 0;
	huffDc: Huffman[] = [new Huffman(), new Huffman(), new Huffman(), new Huffman()];
	huffAc: Huffman[] = [new Huffman(), new Huffman(), new Huffman(), new Huffman()];
	dequant: int32[] = zeros32(256);
	fastAc: int32[] = zeros32(4 * FAST_SIZE);
	comps: Component[] = [new Component(), new Component(), new Component(), new Component()];
	imgHMax: int32 = 0;
	imgVMax: int32 = 0;
	imgMcuX: int32 = 0;
	imgMcuY: int32 = 0;
	imgMcuW: int32 = 0;
	imgMcuH: int32 = 0;
	codeBuffer: uint32 = 0;
	codeBits: int32 = 0;
	marker: int32 = MARKER_NONE;
	nomore: boolean = false;
	progressive: boolean = false;
	specStart: int32 = 0;
	specEnd: int32 = 0;
	succHigh: int32 = 0;
	succLow: int32 = 0;
	eobRun: int32 = 0;
	jfif: boolean = false;
	app14ColorTransform: int32 = -1;
	rgb: int32 = 0;
	scanN: int32 = 0;
	order: int32[] = zeros32(4);
	restartInterval: int32 = 0;
	todo: int32 = 0;
	block: int32[] = zeros32(64);
	idctVal: uint32[] = zerosU32(64);
	idctOut: uint32[] = zerosU32(8);

	constructor(bytes: Readonly<Span<uint8>>, maxSide: int32) {
		super(bytes);
		this.maxSide = maxSide;
	}
}
