// Void Asset — the VP8 key frame decoder: libwebp's lossy path (boolean decoder, intra modes,
// coefficients, inverse transforms, intra prediction, loop filters, fancy chroma upsampling and
// YUV to RGB), alike on every target. libwebp filters and emits behind a rolling row cache; this
// keeps the whole planes, which gives the same pixels because prediction reads the unfiltered
// row in topY, topU and topV.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { Pixels } from "./imageTypes";
import { zeros32, zeros8 } from "./stbCommon";

const BPS: int32 = 32;
const Y_OFF: int32 = BPS + 8;
const U_OFF: int32 = Y_OFF + BPS * 16 + BPS;
const V_OFF: int32 = U_OFF + 16;
const WORK_SIZE: int32 = BPS * 26;

const FRAME_HEADER_SIZE: int32 = 10;
const SEGMENTS: int32 = 4;

// The order the probabilities of BMODES_PROBA have. A macroblock takes one of the first four.
enum Prediction {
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

const PROBAS: int32 = 11;
const BAND_PROBAS: int32 = 3 * PROBAS;
const TYPE_PROBAS: int32 = 8 * BAND_PROBAS;
const I16_AC: int32 = 0;
const I16_DC: int32 = TYPE_PROBAS;
const CHROMA: int32 = 2 * TYPE_PROBAS;
const I4_AC: int32 = 3 * TYPE_PROBAS;

const BANDS: readonly int32[] = [0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 0];
const ZIGZAG: readonly int32[] = [0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15];
const LARGE_VALUE_PROBAS: Readonly<(readonly uint8[])[]> = [
	[173, 148, 140],
	[176, 155, 140, 135],
	[180, 157, 141, 134, 130],
	[254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129],
];

const COEFFS_PROBA: readonly uint8[] = [
	128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
	128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 253, 136, 254, 255, 228,
	219, 128, 128, 128, 128, 128, 189, 129, 242, 255, 227, 213, 255, 219, 128, 128, 128, 106, 126,
	227, 252, 214, 209, 255, 255, 128, 128, 128, 1, 98, 248, 255, 236, 226, 255, 255, 128, 128,
	128, 181, 133, 238, 254, 221, 234, 255, 154, 128, 128, 128, 78, 134, 202, 247, 198, 180, 255,
	219, 128, 128, 128, 1, 185, 249, 255, 243, 255, 128, 128, 128, 128, 128, 184, 150, 247, 255,
	236, 224, 128, 128, 128, 128, 128, 77, 110, 216, 255, 236, 230, 128, 128, 128, 128, 128, 1,
	101, 251, 255, 241, 255, 128, 128, 128, 128, 128, 170, 139, 241, 252, 236, 209, 255, 255, 128,
	128, 128, 37, 116, 196, 243, 228, 255, 255, 255, 128, 128, 128, 1, 204, 254, 255, 245, 255,
	128, 128, 128, 128, 128, 207, 160, 250, 255, 238, 128, 128, 128, 128, 128, 128, 102, 103, 231,
	255, 211, 171, 128, 128, 128, 128, 128, 1, 152, 252, 255, 240, 255, 128, 128, 128, 128, 128,
	177, 135, 243, 255, 234, 225, 128, 128, 128, 128, 128, 80, 129, 211, 255, 194, 224, 128, 128,
	128, 128, 128, 1, 1, 255, 128, 128, 128, 128, 128, 128, 128, 128, 246, 1, 255, 128, 128, 128,
	128, 128, 128, 128, 128, 255, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 198, 35, 237,
	223, 193, 187, 162, 160, 145, 155, 62, 131, 45, 198, 221, 172, 176, 220, 157, 252, 221, 1, 68,
	47, 146, 208, 149, 167, 221, 162, 255, 223, 128, 1, 149, 241, 255, 221, 224, 255, 255, 128,
	128, 128, 184, 141, 234, 253, 222, 220, 255, 199, 128, 128, 128, 81, 99, 181, 242, 176, 190,
	249, 202, 255, 255, 128, 1, 129, 232, 253, 214, 197, 242, 196, 255, 255, 128, 99, 121, 210,
	250, 201, 198, 255, 202, 128, 128, 128, 23, 91, 163, 242, 170, 187, 247, 210, 255, 255, 128,
	1, 200, 246, 255, 234, 255, 128, 128, 128, 128, 128, 109, 178, 241, 255, 231, 245, 255, 255,
	128, 128, 128, 44, 130, 201, 253, 205, 192, 255, 255, 128, 128, 128, 1, 132, 239, 251, 219,
	209, 255, 165, 128, 128, 128, 94, 136, 225, 251, 218, 190, 255, 255, 128, 128, 128, 22, 100,
	174, 245, 186, 161, 255, 199, 128, 128, 128, 1, 182, 249, 255, 232, 235, 128, 128, 128, 128,
	128, 124, 143, 241, 255, 227, 234, 128, 128, 128, 128, 128, 35, 77, 181, 251, 193, 211, 255,
	205, 128, 128, 128, 1, 157, 247, 255, 236, 231, 255, 255, 128, 128, 128, 121, 141, 235, 255,
	225, 227, 255, 255, 128, 128, 128, 45, 99, 188, 251, 195, 217, 255, 224, 128, 128, 128, 1, 1,
	251, 255, 213, 255, 128, 128, 128, 128, 128, 203, 1, 248, 255, 255, 128, 128, 128, 128, 128,
	128, 137, 1, 177, 255, 224, 255, 128, 128, 128, 128, 128, 253, 9, 248, 251, 207, 208, 255,
	192, 128, 128, 128, 175, 13, 224, 243, 193, 185, 249, 198, 255, 255, 128, 73, 17, 171, 221,
	161, 179, 236, 167, 255, 234, 128, 1, 95, 247, 253, 212, 183, 255, 255, 128, 128, 128, 239,
	90, 244, 250, 211, 209, 255, 255, 128, 128, 128, 155, 77, 195, 248, 188, 195, 255, 255, 128,
	128, 128, 1, 24, 239, 251, 218, 219, 255, 205, 128, 128, 128, 201, 51, 219, 255, 196, 186,
	128, 128, 128, 128, 128, 69, 46, 190, 239, 201, 218, 255, 228, 128, 128, 128, 1, 191, 251,
	255, 255, 128, 128, 128, 128, 128, 128, 223, 165, 249, 255, 213, 255, 128, 128, 128, 128, 128,
	141, 124, 248, 255, 255, 128, 128, 128, 128, 128, 128, 1, 16, 248, 255, 255, 128, 128, 128,
	128, 128, 128, 190, 36, 230, 255, 236, 255, 128, 128, 128, 128, 128, 149, 1, 255, 128, 128,
	128, 128, 128, 128, 128, 128, 1, 226, 255, 128, 128, 128, 128, 128, 128, 128, 128, 247, 192,
	255, 128, 128, 128, 128, 128, 128, 128, 128, 240, 128, 255, 128, 128, 128, 128, 128, 128, 128,
	128, 1, 134, 252, 255, 255, 128, 128, 128, 128, 128, 128, 213, 62, 250, 255, 255, 128, 128,
	128, 128, 128, 128, 55, 93, 255, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
	128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
	128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 202, 24, 213, 235, 186, 191, 220, 160, 240,
	175, 255, 126, 38, 182, 232, 169, 184, 228, 174, 255, 187, 128, 61, 46, 138, 219, 151, 178,
	240, 170, 255, 216, 128, 1, 112, 230, 250, 199, 191, 247, 159, 255, 255, 128, 166, 109, 228,
	252, 211, 215, 255, 174, 128, 128, 128, 39, 77, 162, 232, 172, 180, 245, 178, 255, 255, 128,
	1, 52, 220, 246, 198, 199, 249, 220, 255, 255, 128, 124, 74, 191, 243, 183, 193, 250, 221,
	255, 255, 128, 24, 71, 130, 219, 154, 170, 243, 182, 255, 255, 128, 1, 182, 225, 249, 219,
	240, 255, 224, 128, 128, 128, 149, 150, 226, 252, 216, 205, 255, 171, 128, 128, 128, 28, 108,
	170, 242, 183, 194, 254, 223, 255, 255, 128, 1, 81, 230, 252, 204, 203, 255, 192, 128, 128,
	128, 123, 102, 209, 247, 188, 196, 255, 233, 128, 128, 128, 20, 95, 153, 243, 164, 173, 255,
	203, 128, 128, 128, 1, 222, 248, 255, 216, 213, 128, 128, 128, 128, 128, 168, 175, 246, 252,
	235, 205, 255, 255, 128, 128, 128, 47, 116, 215, 255, 211, 212, 255, 255, 128, 128, 128, 1,
	121, 236, 253, 212, 214, 255, 255, 128, 128, 128, 141, 84, 213, 252, 201, 202, 255, 219, 128,
	128, 128, 42, 80, 160, 240, 162, 185, 255, 205, 128, 128, 128, 1, 1, 255, 128, 128, 128, 128,
	128, 128, 128, 128, 244, 1, 255, 128, 128, 128, 128, 128, 128, 128, 128, 238, 1, 255, 128,
	128, 128, 128, 128, 128, 128, 128,
];

const COEFFS_UPDATE_PROBA: readonly uint8[] = [
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 176, 246, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 223, 241, 252, 255, 255, 255, 255, 255, 255, 255, 255, 249, 253,
	253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 244, 252, 255, 255, 255, 255, 255, 255, 255,
	255, 234, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255, 253, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 246, 254, 255, 255, 255, 255, 255, 255, 255, 255, 239, 253, 254, 255,
	255, 255, 255, 255, 255, 255, 255, 254, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	248, 254, 255, 255, 255, 255, 255, 255, 255, 255, 251, 255, 254, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 253, 254, 255, 255, 255,
	255, 255, 255, 255, 255, 251, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255, 254, 255, 254,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 254, 253, 255, 254, 255, 255, 255, 255, 255, 255,
	250, 255, 254, 255, 254, 255, 255, 255, 255, 255, 255, 254, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 217, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 225, 252, 241, 253, 255, 255, 254, 255, 255, 255,
	255, 234, 250, 241, 250, 253, 255, 253, 254, 255, 255, 255, 255, 254, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 223, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255, 238, 253, 254, 254,
	255, 255, 255, 255, 255, 255, 255, 255, 248, 254, 255, 255, 255, 255, 255, 255, 255, 255, 249,
	254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 247, 254, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 253, 254,
	255, 255, 255, 255, 255, 255, 255, 255, 252, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 254, 254, 255, 255, 255, 255, 255,
	255, 255, 255, 253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 254, 253, 255, 255, 255, 255, 255, 255, 255, 255, 250, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 186, 251, 250, 255,
	255, 255, 255, 255, 255, 255, 255, 234, 251, 244, 254, 255, 255, 255, 255, 255, 255, 255, 251,
	251, 243, 253, 254, 255, 254, 255, 255, 255, 255, 255, 253, 254, 255, 255, 255, 255, 255, 255,
	255, 255, 236, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255, 251, 253, 253, 254, 254, 255,
	255, 255, 255, 255, 255, 255, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255, 254, 254, 254,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 254, 254, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 248, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 250, 254, 252, 254, 255, 255, 255, 255, 255, 255, 255, 248, 254, 249,
	253, 255, 255, 255, 255, 255, 255, 255, 255, 253, 253, 255, 255, 255, 255, 255, 255, 255, 255,
	246, 253, 253, 255, 255, 255, 255, 255, 255, 255, 255, 252, 254, 251, 254, 254, 255, 255, 255,
	255, 255, 255, 255, 254, 252, 255, 255, 255, 255, 255, 255, 255, 255, 248, 254, 253, 255, 255,
	255, 255, 255, 255, 255, 255, 253, 255, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255, 251,
	254, 255, 255, 255, 255, 255, 255, 255, 255, 245, 251, 254, 255, 255, 255, 255, 255, 255, 255,
	255, 253, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 251, 253, 255, 255, 255, 255,
	255, 255, 255, 255, 252, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 254, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 252, 255, 255, 255, 255, 255, 255, 255, 255, 255, 249,
	255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 254, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 253, 255, 255, 255, 255, 255, 255, 255, 255, 250, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
	255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
];

const BMODES_PROBA: readonly uint8[] = [
	231, 120, 48, 89, 115, 113, 120, 152, 112, 152, 179, 64, 126, 170, 118, 46, 70, 95, 175, 69,
	143, 80, 85, 82, 72, 155, 103, 56, 58, 10, 171, 218, 189, 17, 13, 152, 114, 26, 17, 163, 44,
	195, 21, 10, 173, 121, 24, 80, 195, 26, 62, 44, 64, 85, 144, 71, 10, 38, 171, 213, 144, 34,
	26, 170, 46, 55, 19, 136, 160, 33, 206, 71, 63, 20, 8, 114, 114, 208, 12, 9, 226, 81, 40, 11,
	96, 182, 84, 29, 16, 36, 134, 183, 89, 137, 98, 101, 106, 165, 148, 72, 187, 100, 130, 157,
	111, 32, 75, 80, 66, 102, 167, 99, 74, 62, 40, 234, 128, 41, 53, 9, 178, 241, 141, 26, 8, 107,
	74, 43, 26, 146, 73, 166, 49, 23, 157, 65, 38, 105, 160, 51, 52, 31, 115, 128, 104, 79, 12,
	27, 217, 255, 87, 17, 7, 87, 68, 71, 44, 114, 51, 15, 186, 23, 47, 41, 14, 110, 182, 183, 21,
	17, 194, 66, 45, 25, 102, 197, 189, 23, 18, 22, 88, 88, 147, 150, 42, 46, 45, 196, 205, 43,
	97, 183, 117, 85, 38, 35, 179, 61, 39, 53, 200, 87, 26, 21, 43, 232, 171, 56, 34, 51, 104,
	114, 102, 29, 93, 77, 39, 28, 85, 171, 58, 165, 90, 98, 64, 34, 22, 116, 206, 23, 34, 43, 166,
	73, 107, 54, 32, 26, 51, 1, 81, 43, 31, 68, 25, 106, 22, 64, 171, 36, 225, 114, 34, 19, 21,
	102, 132, 188, 16, 76, 124, 62, 18, 78, 95, 85, 57, 50, 48, 51, 193, 101, 35, 159, 215, 111,
	89, 46, 111, 60, 148, 31, 172, 219, 228, 21, 18, 111, 112, 113, 77, 85, 179, 255, 38, 120,
	114, 40, 42, 1, 196, 245, 209, 10, 25, 109, 88, 43, 29, 140, 166, 213, 37, 43, 154, 61, 63,
	30, 155, 67, 45, 68, 1, 209, 100, 80, 8, 43, 154, 1, 51, 26, 71, 142, 78, 78, 16, 255, 128,
	34, 197, 171, 41, 40, 5, 102, 211, 183, 4, 1, 221, 51, 50, 17, 168, 209, 192, 23, 25, 82, 138,
	31, 36, 171, 27, 166, 38, 44, 229, 67, 87, 58, 169, 82, 115, 26, 59, 179, 63, 59, 90, 180, 59,
	166, 93, 73, 154, 40, 40, 21, 116, 143, 209, 34, 39, 175, 47, 15, 16, 183, 34, 223, 49, 45,
	183, 46, 17, 33, 183, 6, 98, 15, 32, 183, 57, 46, 22, 24, 128, 1, 54, 17, 37, 65, 32, 73, 115,
	28, 128, 23, 128, 205, 40, 3, 9, 115, 51, 192, 18, 6, 223, 87, 37, 9, 115, 59, 77, 64, 21, 47,
	104, 55, 44, 218, 9, 54, 53, 130, 226, 64, 90, 70, 205, 40, 41, 23, 26, 57, 54, 57, 112, 184,
	5, 41, 38, 166, 213, 30, 34, 26, 133, 152, 116, 10, 32, 134, 39, 19, 53, 221, 26, 114, 32, 73,
	255, 31, 9, 65, 234, 2, 15, 1, 118, 73, 75, 32, 12, 51, 192, 255, 160, 43, 51, 88, 31, 35, 67,
	102, 85, 55, 186, 85, 56, 21, 23, 111, 59, 205, 45, 37, 192, 55, 38, 70, 124, 73, 102, 1, 34,
	98, 125, 98, 42, 88, 104, 85, 117, 175, 82, 95, 84, 53, 89, 128, 100, 113, 101, 45, 75, 79,
	123, 47, 51, 128, 81, 171, 1, 57, 17, 5, 71, 102, 57, 53, 41, 49, 38, 33, 13, 121, 57, 73, 26,
	1, 85, 41, 10, 67, 138, 77, 110, 90, 47, 114, 115, 21, 2, 10, 102, 255, 166, 23, 6, 101, 29,
	16, 10, 85, 128, 101, 196, 26, 57, 18, 10, 102, 102, 213, 34, 20, 43, 117, 20, 15, 36, 163,
	128, 68, 1, 26, 102, 61, 71, 37, 34, 53, 31, 243, 192, 69, 60, 71, 38, 73, 119, 28, 222, 37,
	68, 45, 128, 34, 1, 47, 11, 245, 171, 62, 17, 19, 70, 146, 85, 55, 62, 70, 37, 43, 37, 154,
	100, 163, 85, 160, 1, 63, 9, 92, 136, 28, 64, 32, 201, 85, 75, 15, 9, 9, 64, 255, 184, 119,
	16, 86, 6, 28, 5, 64, 255, 25, 248, 1, 56, 8, 17, 132, 137, 255, 55, 116, 128, 58, 15, 20, 82,
	135, 57, 26, 121, 40, 164, 50, 31, 137, 154, 133, 25, 35, 218, 51, 103, 44, 131, 131, 123, 31,
	6, 158, 86, 40, 64, 135, 148, 224, 45, 183, 128, 22, 26, 17, 131, 240, 154, 14, 1, 209, 45,
	16, 21, 91, 64, 222, 7, 1, 197, 56, 21, 39, 155, 60, 138, 23, 102, 213, 83, 12, 13, 54, 192,
	255, 68, 47, 28, 85, 26, 85, 85, 128, 128, 32, 146, 171, 18, 11, 7, 63, 144, 171, 4, 4, 246,
	35, 27, 10, 146, 174, 171, 12, 26, 128, 190, 80, 35, 99, 180, 80, 126, 54, 45, 85, 126, 47,
	87, 176, 51, 41, 20, 32, 101, 75, 128, 139, 118, 146, 116, 128, 85, 56, 41, 15, 176, 236, 85,
	37, 9, 62, 71, 30, 17, 119, 118, 255, 17, 18, 138, 101, 38, 60, 138, 55, 70, 43, 26, 142, 146,
	36, 19, 30, 171, 255, 97, 27, 20, 138, 45, 61, 62, 219, 1, 81, 188, 64, 32, 41, 20, 117, 151,
	142, 20, 21, 163, 112, 19, 12, 61, 195, 128, 48, 4, 24,
];

const DC_TABLE: readonly int32[] = [
	4, 5, 6, 7, 8, 9, 10, 10, 11, 12, 13, 14, 15, 16, 17, 17, 18, 19, 20, 20, 21, 21, 22, 22, 23,
	23, 24, 25, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 37, 38, 39, 40, 41, 42, 43,
	44, 45, 46, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65,
	66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87,
	88, 89, 91, 93, 95, 96, 98, 100, 101, 102, 104, 106, 108, 110, 112, 114, 116, 118, 122, 124,
	126, 128, 130, 132, 134, 136, 138, 140, 143, 145, 148, 151, 154, 157,
];

const AC_TABLE: readonly int32[] = [
	4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28,
	29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51,
	52, 53, 54, 55, 56, 57, 58, 60, 62, 64, 66, 68, 70, 72, 74, 76, 78, 80, 82, 84, 86, 88, 90,
	92, 94, 96, 98, 100, 102, 104, 106, 108, 110, 112, 114, 116, 119, 122, 125, 128, 131, 134,
	137, 140, 143, 146, 149, 152, 155, 158, 161, 164, 167, 170, 173, 177, 181, 185, 189, 193, 197,
	201, 205, 209, 213, 217, 221, 225, 229, 234, 239, 245, 249, 254, 259, 264, 269, 274, 279, 284,
];

const LOG2_RANGE: readonly int32[] = [
	7, 6, 6, 5, 5, 5, 5, 4, 4, 4, 4, 4, 4, 4, 4, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
	2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
	2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 0,
];

const NEW_RANGE: readonly uint32[] = [
	127, 127, 191, 127, 159, 191, 223, 127, 143, 159, 175, 191, 207, 223, 239, 127, 135, 143, 151,
	159, 167, 175, 183, 191, 199, 207, 215, 223, 231, 239, 247, 127, 131, 135, 139, 143, 147, 151,
	155, 159, 163, 167, 171, 175, 179, 183, 187, 191, 195, 199, 203, 207, 211, 215, 219, 223, 227,
	231, 235, 239, 243, 247, 251, 127, 129, 131, 133, 135, 137, 139, 141, 143, 145, 147, 149, 151,
	153, 155, 157, 159, 161, 163, 165, 167, 169, 171, 173, 175, 177, 179, 181, 183, 185, 187, 189,
	191, 193, 195, 197, 199, 201, 203, 205, 207, 209, 211, 213, 215, 217, 219, 221, 223, 225, 227,
	229, 231, 233, 235, 237, 239, 241, 243, 245, 247, 249, 251, 253, 127,
];

class BitReader {
	bytes: uint8[];
	pos: int32;
	end: int32;
	value: uint32 = 0;
	range: uint32 = 254;
	bits: int32 = -8;
	eof: boolean = false;

	constructor(bytes: uint8[], start: int32, size: int32) {
		this.bytes = bytes;
		this.pos = start;
		this.end = start + size;
	}
}

function load(this br: BitReader): void {
	const at = br.pos;
	if (at + 3 <= br.end) {
		const bytes = br.bytes;
		br.value = (br.value << 24) | ((bytes[at] as uint32) << 16)
			| ((bytes[at + 1] as uint32) << 8) | (bytes[at + 2] as uint32);
		br.bits += 24;
		br.pos = at + 3;
	} else if (at < br.end) {
		br.value = (br.value << 8) | (br.bytes[at] as uint32);
		br.bits += 8;
		br.pos = at + 1;
	} else if (!br.eof) {
		br.value = br.value << 8;
		br.bits += 8;
		br.eof = true;
	} else {
		br.bits = 0;
	}
}

// RFC 6386 §7.2: the value stays below the range, so a first byte of 0xFF is refused.
function start(this br: BitReader): boolean {
	br.load();
	return (br.value >> (br.bits as uint32)) <= br.range;
}

function getBit(this br: BitReader, prob: uint8): int32 {
	let range = br.range;
	if (br.bits < 0) { br.load(); }
	const pos = br.bits as uint32;
	const split = (range * (prob as uint32)) >> 8;
	let bit: int32 = 0;
	if ((br.value >> pos) > split) {
		range -= split + 1;
		br.value -= (split + 1) << pos;
		bit = 1;
	} else {
		range = split;
	}
	if (range <= 0x7E) {
		br.bits -= LOG2_RANGE[range as int32];
		range = NEW_RANGE[range as int32];
	}
	br.range = range;
	return bit;
}

function getSigned(this br: BitReader, v: int32): int32 {
	if (br.bits < 0) { br.load(); }
	const pos = br.bits as uint32;
	const split = br.range >> 1;
	const negative = (br.value >> pos) > split;
	br.bits -= 1;
	if (negative) {
		br.range -= 1;
		br.value -= (split + 1) << pos;
	}
	br.range = br.range | 1;
	return negative ? -v : v;
}

function getFlag(this br: BitReader): boolean {
	return br.getBit(0x80) != 0;
}

function getValue(this br: BitReader, bits: int32): int32 {
	let v: int32 = 0;
	for (let i: int32 = 0; i < bits; i++) { v = (v << 1) | br.getBit(0x80); }
	return v;
}

function getSignedValue(this br: BitReader, bits: int32): int32 {
	const value = br.getValue(bits);
	return br.getFlag() ? -value : value;
}

function getOptionalSigned(this br: BitReader, bits: int32): int32 {
	return br.getFlag() ? br.getSignedValue(bits) : 0;
}

function predictions(count: int32): Prediction[] {
	const modes: Prediction[] = new Array<Prediction>(count);
	for (let i: int32 = 0; i < count; i++) { modes[i] = Prediction.Dc; }
	return modes;
}

class FrameDecoder {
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

function parseSegmentHeader(this d: FrameDecoder): boolean {
	const br = d.modes;
	d.useSegment = br.getFlag();
	if (d.useSegment) {
		d.updateMap = br.getFlag();
		if (br.getFlag()) {
			d.absoluteDelta = br.getFlag();
			for (let s: int32 = 0; s < SEGMENTS; s++) { d.quantizer[s] = br.getOptionalSigned(7); }
			for (let s: int32 = 0; s < SEGMENTS; s++) { d.filterStrength[s] = br.getOptionalSigned(6); }
		}
		if (d.updateMap) {
			for (let s: int32 = 0; s < 3; s++) {
				d.segmentProbas[s] = (br.getFlag() ? br.getValue(8) : 255) as uint8;
			}
		}
	}
	return !br.eof;
}

function parseFilterHeader(this d: FrameDecoder): boolean {
	const br = d.modes;
	d.simpleFilter = br.getFlag();
	d.filterLevel = br.getValue(6);
	d.filterSharpness = br.getValue(3);
	d.useLfDelta = br.getFlag();
	if (d.useLfDelta && br.getFlag()) {
		for (let i: int32 = 0; i < 4; i++) {
			if (br.getFlag()) { d.refLfDelta[i] = br.getSignedValue(6); }
		}
		for (let i: int32 = 0; i < 4; i++) {
			if (br.getFlag()) { d.modeLfDelta[i] = br.getSignedValue(6); }
		}
	}
	return !br.eof;
}

function parsePartitions(this d: FrameDecoder, at: int32, end: int32): boolean {
	const last = (1 << d.modes.getValue(2)) - 1;
	if (end - at < 3 * last) { return false; }
	let start = at + 3 * last;
	for (let p: int32 = 0; p < last; p++) {
		const s = at + 3 * p;
		const declared = (d.bytes[s] as int32) | ((d.bytes[s + 1] as int32) << 8)
			| ((d.bytes[s + 2] as int32) << 16);
		const size = Math.min(declared, end - start);
		const part = new BitReader(d.bytes, start, size);
		if (!part.start()) { return false; }
		d.parts.push(part);
		start += size;
	}
	const part = new BitReader(d.bytes, start, end - start);
	if (!part.start()) { return false; }
	d.parts.push(part);
	return start < end;
}

function clampTo(v: int32, max: int32): int32 {
	return v < 0 ? 0 : v > max ? max : v;
}

function parseQuant(this d: FrameDecoder): void {
	const br = d.modes;
	const base = br.getValue(7);
	const y1Dc = br.getOptionalSigned(4);
	const y2Dc = br.getOptionalSigned(4);
	const y2Ac = br.getOptionalSigned(4);
	const uvDc = br.getOptionalSigned(4);
	const uvAc = br.getOptionalSigned(4);
	for (let s: int32 = 0; s < SEGMENTS; s++) {
		let q = base;
		if (d.useSegment) { q = d.absoluteDelta ? d.quantizer[s] : d.quantizer[s] + base; }
		const m = 6 * s;
		d.quant[m] = DC_TABLE[clampTo(q + y1Dc, 127)];
		d.quant[m + 1] = AC_TABLE[clampTo(q, 127)];
		d.quant[m + 2] = DC_TABLE[clampTo(q + y2Dc, 127)] * 2;
		d.quant[m + 3] = Math.max((AC_TABLE[clampTo(q + y2Ac, 127)] * 101581) >> 16, 8);
		d.quant[m + 4] = DC_TABLE[clampTo(q + uvDc, 117)];
		d.quant[m + 5] = AC_TABLE[clampTo(q + uvAc, 127)];
	}
}

function parseProbas(this d: FrameDecoder): void {
	const br = d.modes;
	for (let i: int32 = 0; i < 4 * TYPE_PROBAS; i++) {
		d.probas[i] = br.getBit(COEFFS_UPDATE_PROBA[i]) != 0
			? br.getValue(8) as uint8
			: COEFFS_PROBA[i];
	}
	d.useSkipProba = br.getFlag();
	if (d.useSkipProba) { d.skipProba = br.getValue(8) as uint8; }
}

function precomputeFilterStrengths(this d: FrameDecoder): void {
	for (let s: int32 = 0; s < SEGMENTS; s++) {
		let base = d.filterLevel;
		if (d.useSegment) {
			base = d.absoluteDelta ? d.filterStrength[s] : d.filterStrength[s] + d.filterLevel;
		}
		for (let i4x4: int32 = 0; i4x4 <= 1; i4x4++) {
			let level = base;
			if (d.useLfDelta) {
				level += d.refLfDelta[0];
				if (i4x4 == 1) { level += d.modeLfDelta[0]; }
			}
			level = clampTo(level, 63);
			if (level == 0) { continue; }
			let inner = level;
			if (d.filterSharpness > 0) {
				inner = inner >> (d.filterSharpness > 4 ? 2 : 1);
				inner = Math.min(inner, 9 - d.filterSharpness);
			}
			inner = Math.max(inner, 1);
			const at = 2 * s + i4x4;
			d.strengthInner[at] = inner;
			d.strengthLimit[at] = 2 * level + inner;
			d.strengthHev[at] = level >= 40 ? 2 : level >= 15 ? 1 : 0;
		}
	}
}

function readBlockMode(br: BitReader, p: int32): Prediction {
	if (br.getBit(BMODES_PROBA[p]) == 0) { return Prediction.Dc; }
	if (br.getBit(BMODES_PROBA[p + 1]) == 0) { return Prediction.TrueMotion; }
	if (br.getBit(BMODES_PROBA[p + 2]) == 0) { return Prediction.Vertical; }
	if (br.getBit(BMODES_PROBA[p + 3]) == 0) {
		if (br.getBit(BMODES_PROBA[p + 4]) == 0) { return Prediction.Horizontal; }
		if (br.getBit(BMODES_PROBA[p + 5]) == 0) { return Prediction.RightDown; }
		return Prediction.VerticalRight;
	}
	if (br.getBit(BMODES_PROBA[p + 6]) == 0) { return Prediction.LeftDown; }
	if (br.getBit(BMODES_PROBA[p + 7]) == 0) { return Prediction.VerticalLeft; }
	if (br.getBit(BMODES_PROBA[p + 8]) == 0) { return Prediction.HorizontalDown; }
	return Prediction.HorizontalUp;
}

function parseIntraMode(this d: FrameDecoder, mbX: int32): void {
	const br = d.modes;
	const top = 4 * mbX;
	if (d.updateMap) {
		d.segment[mbX] = br.getBit(d.segmentProbas[0]) == 0
			? br.getBit(d.segmentProbas[1])
			: br.getBit(d.segmentProbas[2]) + 2;
	}
	d.skip[mbX] = d.useSkipProba && br.getBit(d.skipProba) != 0;
	d.isI4x4[mbX] = br.getBit(145) == 0;
	const luma = 16 * mbX;
	if (!d.isI4x4[mbX]) {
		let mode = Prediction.Dc;
		if (br.getBit(156) != 0) {
			mode = br.getBit(128) != 0 ? Prediction.TrueMotion : Prediction.Horizontal;
		} else if (br.getBit(163) != 0) {
			mode = Prediction.Vertical;
		}
		d.lumaModes[luma] = mode;
		for (let i: int32 = 0; i < 4; i++) {
			d.topModes[top + i] = mode;
			d.leftModes[i] = mode;
		}
	} else {
		for (let y: int32 = 0; y < 4; y++) {
			let mode = d.leftModes[y];
			for (let x: int32 = 0; x < 4; x++) {
				const above = d.topModes[top + x] as int32;
				mode = readBlockMode(br, (above * 10 + (mode as int32)) * 9);
				d.topModes[top + x] = mode;
				d.lumaModes[luma + 4 * y + x] = mode;
			}
			d.leftModes[y] = mode;
		}
	}
	if (br.getBit(142) == 0) {
		d.chromaMode[mbX] = Prediction.Dc;
	} else if (br.getBit(114) == 0) {
		d.chromaMode[mbX] = Prediction.Vertical;
	} else {
		d.chromaMode[mbX] = br.getBit(183) != 0 ? Prediction.TrueMotion : Prediction.Horizontal;
	}
}

// (int16_t) of an int.
function wrapShort(value: int32): int32 {
	return ((value & 0xFFFF) ^ 0x8000) - 0x8000;
}

function readLargeValue(br: BitReader, probas: uint8[], p: int32): int32 {
	if (br.getBit(probas[p + 3]) == 0) {
		if (br.getBit(probas[p + 4]) == 0) { return 2; }
		return 3 + br.getBit(probas[p + 5]);
	}
	if (br.getBit(probas[p + 6]) == 0) {
		if (br.getBit(probas[p + 7]) == 0) { return 5 + br.getBit(159); }
		const high = br.getBit(165);
		return 7 + 2 * high + br.getBit(145);
	}
	const bit1 = br.getBit(probas[p + 8]);
	const category = 2 * bit1 + br.getBit(probas[p + 9 + bit1]);
	let v: int32 = 0;
	for (const prob of LARGE_VALUE_PROBAS[category]) { v = v + v + br.getBit(prob); }
	return v + 3 + (8 << category);
}

// The position of the last coefficient that is not zero, plus one.
function readCoeffs(
	br: BitReader, probas: uint8[], blockType: int32, context: int32,
	dcQuant: int32, acQuant: int32, first: int32, out: int32[], outOff: int32,
): int32 {
	let n = first;
	let p = blockType + BANDS[n] * BAND_PROBAS + context * PROBAS;
	while (n < 16) {
		if (br.getBit(probas[p]) == 0) { return n; }
		while (br.getBit(probas[p + 1]) == 0) {
			n++;
			if (n == 16) { return 16; }
			p = blockType + BANDS[n] * BAND_PROBAS;
		}
		const next = blockType + BANDS[n + 1] * BAND_PROBAS;
		let v: int32 = 1;
		if (br.getBit(probas[p + 2]) == 0) {
			p = next + PROBAS;
		} else {
			v = readLargeValue(br, probas, p);
			p = next + 2 * PROBAS;
		}
		out[outOff + ZIGZAG[n]] = wrapShort(br.getSigned(v) * (n > 0 ? acQuant : dcQuant));
		n++;
	}
	return 16;
}

function transformWht(input: int32[], tmp: int32[], out: int32[]): void {
	for (let i: int32 = 0; i < 4; i++) {
		const a0 = input[i] + input[12 + i];
		const a1 = input[4 + i] + input[8 + i];
		const a2 = input[4 + i] - input[8 + i];
		const a3 = input[i] - input[12 + i];
		tmp[i] = a0 + a1;
		tmp[8 + i] = a0 - a1;
		tmp[4 + i] = a3 + a2;
		tmp[12 + i] = a3 - a2;
	}
	for (let i: int32 = 0; i < 4; i++) {
		const t = 4 * i;
		const dc = tmp[t] + 3;
		const a0 = dc + tmp[t + 3];
		const a1 = tmp[t + 1] + tmp[t + 2];
		const a2 = tmp[t + 1] - tmp[t + 2];
		const a3 = dc - tmp[t + 3];
		const o = 64 * i;
		out[o] = wrapShort((a0 + a1) >> 3);
		out[o + 16] = wrapShort((a3 + a2) >> 3);
		out[o + 32] = wrapShort((a0 - a1) >> 3);
		out[o + 48] = wrapShort((a3 - a2) >> 3);
	}
}

// Two bits per block: 3 for the full transform, 2 when only coefficients 0, 1 and 4 can be set,
// 1 for the DC alone.
function nonZeroCode(codes: uint32, nz: int32, dc: int32): uint32 {
	const code: uint32 = nz > 3 ? 3 : nz > 1 ? 2 : dc != 0 ? 1 : 0;
	return (codes << 2) | code;
}

function parseResiduals(this d: FrameDecoder, mbX: int32, br: BitReader): void {
	const coeffs = d.coeffs;
	const probas = d.probas;
	const q = 6 * d.segment[mbX];
	for (let i: int32 = 0; i < 384; i++) { coeffs[i] = 0; }
	let first: int32 = 0;
	let lumaType = I4_AC;
	if (!d.isI4x4[mbX]) {
		const dc = d.dc;
		for (let i: int32 = 0; i < 16; i++) { dc[i] = 0; }
		const nz = readCoeffs(
			br, probas, I16_DC, d.topNzDc[mbX] + d.leftNzDc, d.quant[q + 2], d.quant[q + 3], 0, dc, 0,
		);
		d.leftNzDc = nz > 0 ? 1 : 0;
		d.topNzDc[mbX] = d.leftNzDc;
		if (nz > 1) {
			transformWht(dc, d.whtScratch, coeffs);
		} else {
			const dc0 = (dc[0] + 3) >> 3;
			for (let i: int32 = 0; i < 256; i += 16) { coeffs[i] = dc0; }
		}
		first = 1;
		lumaType = I16_AC;
	}

	let at: int32 = 0;
	let top = d.topNz[mbX] & 0x0F;
	let left = d.leftNz & 0x0F;
	let nonZeroY: uint32 = 0;
	for (let y: int32 = 0; y < 4; y++) {
		let l = left & 1;
		for (let x: int32 = 0; x < 4; x++) {
			const nz = readCoeffs(
				br, probas, lumaType, l + (top & 1), d.quant[q], d.quant[q + 1], first, coeffs, at,
			);
			l = nz > first ? 1 : 0;
			top = (top >> 1) | (l << 7);
			nonZeroY = nonZeroCode(nonZeroY, nz, coeffs[at]);
			at += 16;
		}
		top = top >> 4;
		left = (left >> 1) | (l << 7);
	}
	let topOut = top;
	let leftOut = left >> 4;

	let nonZeroUv: uint32 = 0;
	for (let ch: int32 = 0; ch < 4; ch += 2) {
		let codes: uint32 = 0;
		top = d.topNz[mbX] >> (4 + ch);
		left = d.leftNz >> (4 + ch);
		for (let y: int32 = 0; y < 2; y++) {
			let l = left & 1;
			for (let x: int32 = 0; x < 2; x++) {
				const nz = readCoeffs(
					br, probas, CHROMA, l + (top & 1), d.quant[q + 4], d.quant[q + 5], 0, coeffs, at,
				);
				l = nz > 0 ? 1 : 0;
				top = (top >> 1) | (l << 3);
				codes = nonZeroCode(codes, nz, coeffs[at]);
				at += 16;
			}
			top = top >> 2;
			left = (left >> 1) | (l << 5);
		}
		nonZeroUv = nonZeroUv | (codes << ((4 * ch) as uint32));
		topOut = topOut | ((top << 4) << ch);
		leftOut = leftOut | ((left & 0xF0) << ch);
	}
	d.topNz[mbX] = topOut & 0xFF;
	d.leftNz = leftOut & 0xFF;
	d.nonZeroY = nonZeroY;
	d.nonZeroUv = nonZeroUv;
}

function decodeMacroblock(this d: FrameDecoder, mbX: int32, br: BitReader): boolean {
	if (d.skip[mbX]) {
		d.leftNz = 0;
		d.topNz[mbX] = 0;
		if (!d.isI4x4[mbX]) {
			d.leftNzDc = 0;
			d.topNzDc[mbX] = 0;
		}
		d.nonZeroY = 0;
		d.nonZeroUv = 0;
	} else {
		d.parseResiduals(mbX, br);
	}
	const strength = 2 * d.segment[mbX] + (d.isI4x4[mbX] ? 1 : 0);
	d.limit[mbX] = d.strengthLimit[strength];
	d.innerLimit[mbX] = d.strengthInner[strength];
	d.hevThreshold[mbX] = d.strengthHev[strength];
	d.filterInner[mbX] = d.isI4x4[mbX] || (d.nonZeroY | d.nonZeroUv) != 0;
	return !br.eof;
}

function clip8(v: int32): int32 {
	return v < 0 ? 0 : v > 255 ? 255 : v;
}

// (a * factor) >> 16 of C's 32-bit product, which wraps for what only a hostile file holds.
function mulHigh(a: int32, factor: int32): int32 {
	if (a >= -60000 && a <= 60000) { return (a * factor) >> 16; }
	const low = (((a & 0xFFFF) as uint32) * (factor as uint32)) >> 16;
	return wrapShort((a >> 16) * factor + (low as int32));
}

function mul1(a: int32): int32 {
	return mulHigh(a, 20091) + a;
}

function mul2(a: int32): int32 {
	return mulHigh(a, 35468);
}

function add(dst: uint8[], at: int32, v: int32): void {
	dst[at] = clip8((dst[at] as int32) + (v >> 3)) as uint8;
}

function addRow(dst: uint8[], at: int32, dc: int32, d: int32, c: int32): void {
	add(dst, at, dc + d);
	add(dst, at + 1, dc + c);
	add(dst, at + 2, dc - c);
	add(dst, at + 3, dc - d);
}

function transformFull(input: int32[], i: int32, tmp: int32[], dst: uint8[], at: int32): void {
	for (let n: int32 = 0; n < 4; n++) {
		const s = i + n;
		const a = input[s] + input[s + 8];
		const b = input[s] - input[s + 8];
		const c = mul2(input[s + 4]) - mul1(input[s + 12]);
		const d = mul1(input[s + 4]) + mul2(input[s + 12]);
		const t = 4 * n;
		tmp[t] = a + d;
		tmp[t + 1] = b + c;
		tmp[t + 2] = b - c;
		tmp[t + 3] = a - d;
	}
	for (let n: int32 = 0; n < 4; n++) {
		const dc = tmp[n] + 4;
		const a = dc + tmp[n + 8];
		const b = dc - tmp[n + 8];
		const c = mul2(tmp[n + 4]) - mul1(tmp[n + 12]);
		const d = mul1(tmp[n + 4]) + mul2(tmp[n + 12]);
		const o = at + n * BPS;
		add(dst, o, a + d);
		add(dst, o + 1, b + c);
		add(dst, o + 2, b - c);
		add(dst, o + 3, a - d);
	}
}

function transformAc3(input: int32[], i: int32, dst: uint8[], at: int32): void {
	const a = input[i] + 4;
	const c4 = mul2(input[i + 4]);
	const d4 = mul1(input[i + 4]);
	const c1 = mul2(input[i + 1]);
	const d1 = mul1(input[i + 1]);
	addRow(dst, at, a + d4, d1, c1);
	addRow(dst, at + BPS, a + c4, d1, c1);
	addRow(dst, at + 2 * BPS, a - c4, d1, c1);
	addRow(dst, at + 3 * BPS, a - d4, d1, c1);
}

function transformDc(input: int32[], i: int32, dst: uint8[], at: int32): void {
	const dc = input[i] + 4;
	for (let y: int32 = 0; y < 4; y++) { addRow(dst, at + y * BPS, dc, 0, 0); }
}

function transformBlock(this d: FrameDecoder, code: uint32, i: int32, at: int32): void {
	if (code == 3) {
		transformFull(d.coeffs, i, d.whtScratch, d.work, at);
	} else if (code == 2) {
		transformAc3(d.coeffs, i, d.work, at);
	} else if (code == 1) {
		transformDc(d.coeffs, i, d.work, at);
	}
}

function transformChroma(this d: FrameDecoder, codes: uint32, i: int32, at: int32): void {
	if ((codes & 0xFF) == 0) { return; }
	const full = (codes & 0xAA) != 0;
	for (let n: int32 = 0; n < 4; n++) {
		const block = i + 16 * n;
		const o = at + (n & 1) * 4 + (n >> 1) * 4 * BPS;
		if (full) {
			transformFull(d.coeffs, block, d.whtScratch, d.work, o);
		} else if (d.coeffs[block] != 0) {
			transformDc(d.coeffs, block, d.work, o);
		}
	}
}

function fillBlock(dst: uint8[], at: int32, size: int32, value: int32): void {
	const v = value as uint8;
	for (let y: int32 = 0; y < size; y++) {
		const row = at + y * BPS;
		for (let x: int32 = 0; x < size; x++) { dst[row + x] = v; }
	}
}

function predictTrueMotion(dst: uint8[], at: int32, size: int32): void {
	const top = at - BPS;
	const corner = dst[top - 1] as int32;
	for (let y: int32 = 0; y < size; y++) {
		const row = at + y * BPS;
		const delta = (dst[row - 1] as int32) - corner;
		for (let x: int32 = 0; x < size; x++) {
			dst[row + x] = clip8((dst[top + x] as int32) + delta) as uint8;
		}
	}
}

// A sample outside the picture stays out of the mean.
function predictDc(dst: uint8[], at: int32, size: int32, hasLeft: boolean, hasTop: boolean): void {
	if (!hasLeft && !hasTop) {
		fillBlock(dst, at, size, 0x80);
		return;
	}
	let sum: int32 = 0;
	for (let i: int32 = 0; i < size; i++) {
		if (hasTop) { sum += dst[at - BPS + i] as int32; }
		if (hasLeft) { sum += dst[at - 1 + i * BPS] as int32; }
	}
	const count = hasLeft && hasTop ? 2 * size : size;
	fillBlock(dst, at, size, (sum + count / 2) / count);
}

// A macroblock of luma (16) or chroma (8).
function predictBlock(
	dst: uint8[], at: int32, size: int32, mode: Prediction, hasLeft: boolean, hasTop: boolean,
): void {
	match (mode) {
		Prediction.TrueMotion => predictTrueMotion(dst, at, size),
		Prediction.Vertical => {
			for (let y: int32 = 0; y < size; y++) {
				const row = at + y * BPS;
				for (let x: int32 = 0; x < size; x++) { dst[row + x] = dst[at - BPS + x]; }
			}
		},
		Prediction.Horizontal => {
			for (let y: int32 = 0; y < size; y++) {
				const row = at + y * BPS;
				const v = dst[row - 1];
				for (let x: int32 = 0; x < size; x++) { dst[row + x] = v; }
			}
		},
		_ => predictDc(dst, at, size, hasLeft, hasTop),
	};
}

function avg3(a: int32, b: int32, c: int32): uint8 {
	return ((a + 2 * b + c + 2) >> 2) as uint8;
}

function avg2(a: int32, b: int32): uint8 {
	return ((a + b + 1) >> 1) as uint8;
}

// The 4x4 predictors, named as in RFC 6386 §12.3: a..h the row above, i..l the left column, x the
// corner; r0 to r3 are the rows.
@inline
function above(dst: uint8[], r0: int32, n: int32): int32 {
	return dst[r0 - BPS + n] as int32;
}

@inline
function left(dst: uint8[], r0: int32, n: int32): int32 {
	return dst[r0 + n * BPS - 1] as int32;
}

function predictMean4(dst: uint8[], r0: int32): void {
	let sum: int32 = 4;
	for (let n: int32 = 0; n < 4; n++) { sum += above(dst, r0, n) + left(dst, r0, n); }
	fillBlock(dst, r0, 4, sum >> 3);
}

function predictVertical4(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const e = above(dst, r0, 4);
	const v0 = avg3(x, a, b);
	const v1 = avg3(a, b, c);
	const v2 = avg3(b, c, d);
	const v3 = avg3(c, d, e);
	for (let row = r0; row <= r3; row += BPS) {
		dst[row] = v0;
		dst[row + 1] = v1;
		dst[row + 2] = v2;
		dst[row + 3] = v3;
	}
}

function predictHorizontal4(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const l = left(dst, r0, 3);
	const v0 = avg3(x, i, j);
	const v1 = avg3(i, j, k);
	const v2 = avg3(j, k, l);
	const v3 = avg3(k, l, l);
	for (let n: int32 = 0; n < 4; n++) {
		dst[r0 + n] = v0;
		dst[r1 + n] = v1;
		dst[r2 + n] = v2;
		dst[r3 + n] = v3;
	}
}

function predictRightDown(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const l = left(dst, r0, 3);
	dst[r3] = avg3(j, k, l);
	const v1 = avg3(i, j, k);
	dst[r3 + 1] = v1;
	dst[r2] = v1;
	const v2 = avg3(x, i, j);
	dst[r3 + 2] = v2;
	dst[r2 + 1] = v2;
	dst[r1] = v2;
	const v3 = avg3(a, x, i);
	dst[r3 + 3] = v3;
	dst[r2 + 2] = v3;
	dst[r1 + 1] = v3;
	dst[r0] = v3;
	const v4 = avg3(b, a, x);
	dst[r2 + 3] = v4;
	dst[r1 + 2] = v4;
	dst[r0 + 1] = v4;
	const v5 = avg3(c, b, a);
	dst[r1 + 3] = v5;
	dst[r0 + 2] = v5;
	dst[r0 + 3] = avg3(d, c, b);
}

function predictVerticalRight(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const v0 = avg2(x, a);
	dst[r0] = v0;
	dst[r2 + 1] = v0;
	const v1 = avg2(a, b);
	dst[r0 + 1] = v1;
	dst[r2 + 2] = v1;
	const v2 = avg2(b, c);
	dst[r0 + 2] = v2;
	dst[r2 + 3] = v2;
	dst[r0 + 3] = avg2(c, d);
	dst[r3] = avg3(k, j, i);
	dst[r2] = avg3(j, i, x);
	const v3 = avg3(i, x, a);
	dst[r1] = v3;
	dst[r3 + 1] = v3;
	const v4 = avg3(x, a, b);
	dst[r1 + 1] = v4;
	dst[r3 + 2] = v4;
	const v5 = avg3(a, b, c);
	dst[r1 + 2] = v5;
	dst[r3 + 3] = v5;
	dst[r1 + 3] = avg3(b, c, d);
}

function predictLeftDown(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const e = above(dst, r0, 4);
	const f = above(dst, r0, 5);
	const g = above(dst, r0, 6);
	const h = above(dst, r0, 7);
	dst[r0] = avg3(a, b, c);
	const v1 = avg3(b, c, d);
	dst[r0 + 1] = v1;
	dst[r1] = v1;
	const v2 = avg3(c, d, e);
	dst[r0 + 2] = v2;
	dst[r1 + 1] = v2;
	dst[r2] = v2;
	const v3 = avg3(d, e, f);
	dst[r0 + 3] = v3;
	dst[r1 + 2] = v3;
	dst[r2 + 1] = v3;
	dst[r3] = v3;
	const v4 = avg3(e, f, g);
	dst[r1 + 3] = v4;
	dst[r2 + 2] = v4;
	dst[r3 + 1] = v4;
	const v5 = avg3(f, g, h);
	dst[r2 + 3] = v5;
	dst[r3 + 2] = v5;
	dst[r3 + 3] = avg3(g, h, h);
}

function predictVerticalLeft(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const e = above(dst, r0, 4);
	const f = above(dst, r0, 5);
	const g = above(dst, r0, 6);
	const h = above(dst, r0, 7);
	dst[r0] = avg2(a, b);
	const v0 = avg2(b, c);
	dst[r0 + 1] = v0;
	dst[r2] = v0;
	const v1 = avg2(c, d);
	dst[r0 + 2] = v1;
	dst[r2 + 1] = v1;
	const v2 = avg2(d, e);
	dst[r0 + 3] = v2;
	dst[r2 + 2] = v2;
	dst[r1] = avg3(a, b, c);
	const v3 = avg3(b, c, d);
	dst[r1 + 1] = v3;
	dst[r3] = v3;
	const v4 = avg3(c, d, e);
	dst[r1 + 2] = v4;
	dst[r3 + 1] = v4;
	const v5 = avg3(d, e, f);
	dst[r1 + 3] = v5;
	dst[r3 + 2] = v5;
	dst[r2 + 3] = avg3(e, f, g);
	dst[r3 + 3] = avg3(f, g, h);
}

function predictHorizontalDown(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const l = left(dst, r0, 3);
	const v0 = avg2(i, x);
	dst[r0] = v0;
	dst[r1 + 2] = v0;
	const v1 = avg2(j, i);
	dst[r1] = v1;
	dst[r2 + 2] = v1;
	const v2 = avg2(k, j);
	dst[r2] = v2;
	dst[r3 + 2] = v2;
	dst[r3] = avg2(l, k);
	dst[r0 + 3] = avg3(a, b, c);
	dst[r0 + 2] = avg3(x, a, b);
	const v3 = avg3(i, x, a);
	dst[r0 + 1] = v3;
	dst[r1 + 3] = v3;
	const v4 = avg3(j, i, x);
	dst[r1 + 1] = v4;
	dst[r2 + 3] = v4;
	const v5 = avg3(k, j, i);
	dst[r2 + 1] = v5;
	dst[r3 + 3] = v5;
	dst[r3 + 1] = avg3(l, k, j);
}

function predictHorizontalUp(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const l = left(dst, r0, 3);
	dst[r0] = avg2(i, j);
	const v0 = avg2(j, k);
	dst[r0 + 2] = v0;
	dst[r1] = v0;
	const v1 = avg2(k, l);
	dst[r1 + 2] = v1;
	dst[r2] = v1;
	dst[r0 + 1] = avg3(i, j, k);
	const v2 = avg3(j, k, l);
	dst[r0 + 3] = v2;
	dst[r1 + 1] = v2;
	const v3 = avg3(k, l, l);
	dst[r1 + 3] = v3;
	dst[r2 + 1] = v3;
	const last = l as uint8;
	dst[r2 + 2] = last;
	dst[r2 + 3] = last;
	for (let n: int32 = 0; n < 4; n++) { dst[r3 + n] = last; }
}

function predict4x4(dst: uint8[], r0: int32, mode: Prediction): void {
	match (mode) {
		Prediction.Dc => predictMean4(dst, r0),
		Prediction.TrueMotion => predictTrueMotion(dst, r0, 4),
		Prediction.Vertical => predictVertical4(dst, r0),
		Prediction.Horizontal => predictHorizontal4(dst, r0),
		Prediction.RightDown => predictRightDown(dst, r0),
		Prediction.VerticalRight => predictVerticalRight(dst, r0),
		Prediction.LeftDown => predictLeftDown(dst, r0),
		Prediction.VerticalLeft => predictVerticalLeft(dst, r0),
		Prediction.HorizontalDown => predictHorizontalDown(dst, r0),
		Prediction.HorizontalUp => predictHorizontalUp(dst, r0),
	};
}

function copySamples(dst: uint8[], to: int32, src: uint8[], from: int32, count: int32): void {
	for (let i: int32 = 0; i < count; i++) { dst[to + i] = src[from + i]; }
}

function startRow(this d: FrameDecoder, mbY: int32): void {
	const work = d.work;
	for (let y: int32 = 0; y < 16; y++) { work[Y_OFF + y * BPS - 1] = 129; }
	for (let y: int32 = 0; y < 8; y++) {
		work[U_OFF + y * BPS - 1] = 129;
		work[V_OFF + y * BPS - 1] = 129;
	}
	if (mbY > 0) {
		work[Y_OFF - BPS - 1] = 129;
		work[U_OFF - BPS - 1] = 129;
		work[V_OFF - BPS - 1] = 129;
	} else {
		for (let x: int32 = -1; x < 20; x++) { work[Y_OFF - BPS + x] = 127; }
		for (let x: int32 = -1; x < 8; x++) {
			work[U_OFF - BPS + x] = 127;
			work[V_OFF - BPS + x] = 127;
		}
	}
}

function reconstruct(this d: FrameDecoder, mbX: int32, mbY: int32): void {
	const work = d.work;
	if (mbX > 0) {
		for (let y: int32 = -1; y < 16; y++) {
			copySamples(work, Y_OFF + y * BPS - 4, work, Y_OFF + y * BPS + 12, 4);
		}
		for (let y: int32 = -1; y < 8; y++) {
			copySamples(work, U_OFF + y * BPS - 4, work, U_OFF + y * BPS + 4, 4);
			copySamples(work, V_OFF + y * BPS - 4, work, V_OFF + y * BPS + 4, 4);
		}
	}
	if (mbY > 0) {
		copySamples(work, Y_OFF - BPS, d.topY, 16 * mbX, 16);
		copySamples(work, U_OFF - BPS, d.topU, 8 * mbX, 8);
		copySamples(work, V_OFF - BPS, d.topV, 8 * mbX, 8);
	}

	if (d.isI4x4[mbX]) {
		const topRight = Y_OFF - BPS + 16;
		if (mbY > 0) {
			if (mbX >= d.mbW - 1) {
				const edge = d.topY[16 * mbX + 15];
				for (let i: int32 = 0; i < 4; i++) { work[topRight + i] = edge; }
			} else {
				copySamples(work, topRight, d.topY, 16 * mbX + 16, 4);
			}
		}
		for (let y: int32 = 4; y < 16; y += 4) { copySamples(work, topRight + y * BPS, work, topRight, 4); }
		for (let n: int32 = 0; n < 16; n++) {
			const at = Y_OFF + (n & 3) * 4 + (n >> 2) * 4 * BPS;
			predict4x4(work, at, d.lumaModes[16 * mbX + n]);
			d.transformBlock((d.nonZeroY >> ((30 - 2 * n) as uint32)) & 3, 16 * n, at);
		}
	} else {
		predictBlock(work, Y_OFF, 16, d.lumaModes[16 * mbX], mbX > 0, mbY > 0);
		for (let n: int32 = 0; n < 16; n++) {
			const at = Y_OFF + (n & 3) * 4 + (n >> 2) * 4 * BPS;
			d.transformBlock((d.nonZeroY >> ((30 - 2 * n) as uint32)) & 3, 16 * n, at);
		}
	}
	predictBlock(work, U_OFF, 8, d.chromaMode[mbX], mbX > 0, mbY > 0);
	predictBlock(work, V_OFF, 8, d.chromaMode[mbX], mbX > 0, mbY > 0);
	d.transformChroma(d.nonZeroUv, 256, U_OFF);
	d.transformChroma(d.nonZeroUv >> 8, 320, V_OFF);

	copySamples(d.topY, 16 * mbX, work, Y_OFF + 15 * BPS, 16);
	copySamples(d.topU, 8 * mbX, work, U_OFF + 7 * BPS, 8);
	copySamples(d.topV, 8 * mbX, work, V_OFF + 7 * BPS, 8);

	const y0 = (mbY * d.strideY + mbX) * 16;
	const uv0 = (mbY * d.strideUv + mbX) * 8;
	for (let y: int32 = 0; y < 16; y++) {
		copySamples(d.planeY, y0 + y * d.strideY, work, Y_OFF + y * BPS, 16);
	}
	for (let y: int32 = 0; y < 8; y++) {
		copySamples(d.planeU, uv0 + y * d.strideUv, work, U_OFF + y * BPS, 8);
		copySamples(d.planeV, uv0 + y * d.strideUv, work, V_OFF + y * BPS, 8);
	}
}

function clampSigned(v: int32): int32 {
	return v < -128 ? -128 : v > 127 ? 127 : v;
}

function clampSigned5(v: int32): int32 {
	return v < -16 ? -16 : v > 15 ? 15 : v;
}

function filter2(p: uint8[], at: int32, step: int32): void {
	const p1 = p[at - 2 * step] as int32;
	const p0 = p[at - step] as int32;
	const q0 = p[at] as int32;
	const q1 = p[at + step] as int32;
	const a = 3 * (q0 - p0) + clampSigned(p1 - q1);
	p[at - step] = clip8(p0 + clampSigned5((a + 3) >> 3)) as uint8;
	p[at] = clip8(q0 - clampSigned5((a + 4) >> 3)) as uint8;
}

function filter4(p: uint8[], at: int32, step: int32): void {
	const p1 = p[at - 2 * step] as int32;
	const p0 = p[at - step] as int32;
	const q0 = p[at] as int32;
	const q1 = p[at + step] as int32;
	const a = 3 * (q0 - p0);
	const a1 = clampSigned5((a + 4) >> 3);
	const a2 = clampSigned5((a + 3) >> 3);
	const a3 = (a1 + 1) >> 1;
	p[at - 2 * step] = clip8(p1 + a3) as uint8;
	p[at - step] = clip8(p0 + a2) as uint8;
	p[at] = clip8(q0 - a1) as uint8;
	p[at + step] = clip8(q1 - a3) as uint8;
}

function filter6(p: uint8[], at: int32, step: int32): void {
	const p2 = p[at - 3 * step] as int32;
	const p1 = p[at - 2 * step] as int32;
	const p0 = p[at - step] as int32;
	const q0 = p[at] as int32;
	const q1 = p[at + step] as int32;
	const q2 = p[at + 2 * step] as int32;
	const a = clampSigned(3 * (q0 - p0) + clampSigned(p1 - q1));
	const a1 = (27 * a + 63) >> 7;
	const a2 = (18 * a + 63) >> 7;
	const a3 = (9 * a + 63) >> 7;
	p[at - 3 * step] = clip8(p2 + a3) as uint8;
	p[at - 2 * step] = clip8(p1 + a2) as uint8;
	p[at - step] = clip8(p0 + a1) as uint8;
	p[at] = clip8(q0 - a1) as uint8;
	p[at + step] = clip8(q1 - a2) as uint8;
	p[at + 2 * step] = clip8(q2 - a3) as uint8;
}

function filterEdgeSimple(p: uint8[], start: int32, across: int32, along: int32, limit: int32): void {
	const edgeLimit = 2 * limit + 1;
	for (let i: int32 = 0; i < 16; i++) {
		const at = start + i * along;
		const p1 = p[at - 2 * across] as int32;
		const p0 = p[at - across] as int32;
		const q0 = p[at] as int32;
		const q1 = p[at + across] as int32;
		if (4 * Math.abs(p0 - q0) + Math.abs(p1 - q1) <= edgeLimit) { filter2(p, at, across); }
	}
}

// One edge of `size` samples. A macroblock edge changes three samples on each side, an inner edge
// two.
function filterEdge(
	p: uint8[], start: int32, across: int32, along: int32, size: int32,
	limit: int32, inner: int32, hev: int32, macroblockEdge: boolean,
): void {
	const edgeLimit = 2 * limit + 1;
	for (let i: int32 = 0; i < size; i++) {
		const at = start + i * along;
		const p1 = p[at - 2 * across] as int32;
		const p0 = p[at - across] as int32;
		const q0 = p[at] as int32;
		const q1 = p[at + across] as int32;
		if (4 * Math.abs(p0 - q0) + Math.abs(p1 - q1) > edgeLimit) { continue; }
		const dp = Math.abs(p1 - p0);
		const dq = Math.abs(q1 - q0);
		if (dp > inner || dq > inner) { continue; }
		const p2 = p[at - 3 * across] as int32;
		const q2 = p[at + 2 * across] as int32;
		if (Math.abs(p2 - p1) > inner || Math.abs(q2 - q1) > inner) { continue; }
		const p3 = p[at - 4 * across] as int32;
		const q3 = p[at + 3 * across] as int32;
		if (Math.abs(p3 - p2) > inner || Math.abs(q3 - q2) > inner) { continue; }
		if (dp > hev || dq > hev) {
			filter2(p, at, across);
		} else if (macroblockEdge) {
			filter6(p, at, across);
		} else {
			filter4(p, at, across);
		}
	}
}

function filterSimple(this d: FrameDecoder, mbX: int32, mbY: int32): void {
	const limit = d.limit[mbX];
	const stride = d.strideY;
	const at = (mbY * stride + mbX) * 16;
	if (mbX > 0) { filterEdgeSimple(d.planeY, at, 1, stride, limit + 4); }
	if (d.filterInner[mbX]) {
		for (let k: int32 = 4; k < 16; k += 4) { filterEdgeSimple(d.planeY, at + k, 1, stride, limit); }
	}
	if (mbY > 0) { filterEdgeSimple(d.planeY, at, stride, 1, limit + 4); }
	if (d.filterInner[mbX]) {
		for (let k: int32 = 4; k < 16; k += 4) {
			filterEdgeSimple(d.planeY, at + k * stride, stride, 1, limit);
		}
	}
}

function filterComplex(this d: FrameDecoder, mbX: int32, mbY: int32): void {
	const limit = d.limit[mbX];
	const edge = limit + 4;
	const inner = d.innerLimit[mbX];
	const hev = d.hevThreshold[mbX];
	const sy = d.strideY;
	const suv = d.strideUv;
	const y = (mbY * sy + mbX) * 16;
	const uv = (mbY * suv + mbX) * 8;
	if (mbX > 0) {
		filterEdge(d.planeY, y, 1, sy, 16, edge, inner, hev, true);
		filterEdge(d.planeU, uv, 1, suv, 8, edge, inner, hev, true);
		filterEdge(d.planeV, uv, 1, suv, 8, edge, inner, hev, true);
	}
	if (d.filterInner[mbX]) {
		for (let k: int32 = 4; k < 16; k += 4) {
			filterEdge(d.planeY, y + k, 1, sy, 16, limit, inner, hev, false);
		}
		filterEdge(d.planeU, uv + 4, 1, suv, 8, limit, inner, hev, false);
		filterEdge(d.planeV, uv + 4, 1, suv, 8, limit, inner, hev, false);
	}
	if (mbY > 0) {
		filterEdge(d.planeY, y, sy, 1, 16, edge, inner, hev, true);
		filterEdge(d.planeU, uv, suv, 1, 8, edge, inner, hev, true);
		filterEdge(d.planeV, uv, suv, 1, 8, edge, inner, hev, true);
	}
	if (d.filterInner[mbX]) {
		for (let k: int32 = 4; k < 16; k += 4) {
			filterEdge(d.planeY, y + k * sy, sy, 1, 16, limit, inner, hev, false);
		}
		filterEdge(d.planeU, uv + 4 * suv, suv, 1, 8, limit, inner, hev, false);
		filterEdge(d.planeV, uv + 4 * suv, suv, 1, 8, limit, inner, hev, false);
	}
}

function parseFrame(this d: FrameDecoder): boolean {
	for (let mbY: int32 = 0; mbY < d.mbH; mbY++) {
		const part = d.parts[mbY & (d.parts.length - 1)];
		for (let i: int32 = 0; i < 4; i++) { d.leftModes[i] = Prediction.Dc; }
		for (let mbX: int32 = 0; mbX < d.mbW; mbX++) { d.parseIntraMode(mbX); }
		if (d.modes.eof) { return false; }
		d.leftNz = 0;
		d.leftNzDc = 0;
		d.startRow(mbY);
		for (let mbX: int32 = 0; mbX < d.mbW; mbX++) {
			if (!d.decodeMacroblock(mbX, part)) { return false; }
			d.reconstruct(mbX, mbY);
		}
		if (d.filterLevel == 0) { continue; }
		for (let mbX: int32 = 0; mbX < d.mbW; mbX++) {
			if (d.limit[mbX] == 0) { continue; }
			if (d.simpleFilter) {
				d.filterSimple(mbX, mbY);
			} else {
				d.filterComplex(mbX, mbY);
			}
		}
	}
	return true;
}

function clipYuv(v: int32): uint32 {
	return (v < 0 ? 0 : v > 16383 ? 255 : v >> 6) as uint32;
}

// chroma holds U in its low half and V in its high half.
function rgbaWord(luma: uint8, chroma: uint32): uint32 {
	const y = ((luma as int32) * 19077) >> 8;
	const u = (chroma & 0xFF) as int32;
	const v = ((chroma >> 16) & 0xFF) as int32;
	const r = clipYuv(y + ((v * 26149) >> 8) - 14234);
	const g = clipYuv(y - ((u * 6419) >> 8) - ((v * 13320) >> 8) + 8708);
	const b = clipYuv(y + ((u * 33050) >> 8) - 17685);
	return 0xFF000000 | (b << 16) | (g << 8) | r;
}

// libwebp's fancy upsampling, one output row at a time: each pixel takes 9/16 of its own chroma
// sample, 3/16 of the two beside it and 1/16 of the one across.
function emitRow(this d: FrameDecoder, out: uint32[], y: int32): void {
	const width = d.width;
	const near = (y >> 1) * d.strideUv;
	const lastRow = ((d.height + 1) >> 1) - 1;
	const farRow = (y & 1) == 1 ? Math.min((y >> 1) + 1, lastRow) : Math.max((y >> 1) - 1, 0);
	const far = farRow * d.strideUv;
	const us = d.planeU;
	const vs = d.planeV;
	const luma = y * d.strideY;
	const row = y * width;
	let nearLeft: uint32 = (us[near] as uint32) | ((vs[near] as uint32) << 16);
	let farLeft: uint32 = (us[far] as uint32) | ((vs[far] as uint32) << 16);
	out[row] = rgbaWord(d.planeY[luma], (3 * nearLeft + farLeft + 0x00020002) >> 2);
	const lastPair = (width - 1) >> 1;
	for (let x: int32 = 1; x <= lastPair; x++) {
		const nearRight: uint32 = (us[near + x] as uint32) | ((vs[near + x] as uint32) << 16);
		const farRight: uint32 = (us[far + x] as uint32) | ((vs[far + x] as uint32) << 16);
		const sum = nearLeft + nearRight + farLeft + farRight + 0x00080008;
		const left = (((sum + 2 * (nearRight + farLeft)) >> 3) + nearLeft) >> 1;
		const right = (((sum + 2 * (nearLeft + farRight)) >> 3) + nearRight) >> 1;
		out[row + 2 * x - 1] = rgbaWord(d.planeY[luma + 2 * x - 1], left);
		out[row + 2 * x] = rgbaWord(d.planeY[luma + 2 * x], right);
		nearLeft = nearRight;
		farLeft = farRight;
	}
	if ((width & 1) == 0) {
		out[row + width - 1] = rgbaWord(
			d.planeY[luma + width - 1], (3 * nearLeft + farLeft + 0x00020002) >> 2,
		);
	}
}

// VP8GetInfo and VP8Decode: the frame in bytes[start, start + size).
export function decodeVp8(bytes: uint8[], start: int32, size: int32): Result<Pixels, string> {
	if (size < FRAME_HEADER_SIZE) { return Result.err("truncated VP8 header"); }
	const bits = (bytes[start] as int32) | ((bytes[start + 1] as int32) << 8)
		| ((bytes[start + 2] as int32) << 16);
	if (bytes[start + 3] != 0x9D || bytes[start + 4] != 0x01 || bytes[start + 5] != 0x2A) {
		return Result.err("bad VP8 signature");
	}
	if ((bits & 1) != 0) { return Result.err("not a VP8 key frame"); }
	if (((bits >> 1) & 7) > 3) { return Result.err("unknown VP8 profile"); }
	if (((bits >> 4) & 1) == 0) { return Result.err("VP8 frame not displayable"); }
	const width = ((bytes[start + 6] as int32) | ((bytes[start + 7] as int32) << 8)) & 0x3FFF;
	const height = ((bytes[start + 8] as int32) | ((bytes[start + 9] as int32) << 8)) & 0x3FFF;
	if (width == 0 || height == 0) { return Result.err("empty VP8 frame"); }
	const modesSize = bits >> 5;
	const modesStart = start + FRAME_HEADER_SIZE;
	const end = start + size;
	if (modesSize > end - modesStart) { return Result.err("bad VP8 partition length"); }

	const modes = new BitReader(bytes, modesStart, modesSize);
	if (!modes.start()) { return Result.err("bad VP8 first partition"); }
	modes.getFlag();
	modes.getFlag();
	const d = new FrameDecoder(bytes, modes, width, height);
	if (!d.parseSegmentHeader()) { return Result.err("bad VP8 segment header"); }
	if (!d.parseFilterHeader()) { return Result.err("bad VP8 filter header"); }
	if (!d.parsePartitions(modesStart + modesSize, end)) { return Result.err("bad VP8 partitions"); }
	d.parseQuant();
	modes.getFlag();
	d.parseProbas();
	d.precomputeFilterStrengths();
	if (!d.parseFrame()) { return Result.err("truncated VP8 frame"); }

	let pixels: uint32[] = new Array<uint32>(width * height);
	for (let y: int32 = 0; y < height; y++) { d.emitRow(pixels, y); }
	return Result.ok({ pixels: move pixels, width: width, height: height });
}
