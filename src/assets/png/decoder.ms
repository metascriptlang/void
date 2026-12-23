import { StbContext, zeros16, zeros8 } from "../stbCommon";

export const DEPTH_SCALE: readonly int32[] = [0, 0xff, 0x55, 0, 0x11, 0, 0, 0, 0x01];

export class PngDecoder extends StbContext {
	maxSide: int32;
	imgX: int32 = 0;
	imgY: int32 = 0;
	imgN: int32 = 0;
	imgOutN: int32 = 0;
	depth: int32 = 0;
	color: int32 = 0;
	interlace: int32 = 0;
	first: boolean = true;
	isIphone: boolean = false;
	headerOnly: boolean = false;
	palette: uint8[] = zeros8(1024);
	palLen: int32 = 0;
	palImgN: int32 = 0;
	hasTrans: boolean = false;
	tc: uint8[] = zeros8(3);
	tc16: uint16[] = zeros16(3);
	idata: uint8[] = [];
	ioff: int32 = 0;
	expanded: uint8[] = [];
	expandedLen: int32 = 0;
	out: Vec<uint8> = [];
	out16: Vec<uint16> = [];

	constructor(bytes: Readonly<Span<uint8>>, maxSide: int32) {
		super(bytes);
		this.maxSide = maxSide;
	}
}
