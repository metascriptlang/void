// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { zeros32 } from "../stbCommon";
import { BitReader } from "../bitReader";
import { Transform, TransformKind } from "./transforms";

export const LITERALS: int32 = 256;
const LENGTH_CODES: int32 = 24;

export const CACHE_CODES: int32 = LITERALS + LENGTH_CODES;

export const MAX_CACHE_BITS: int32 = 11;

export class LosslessDecoder {
	br: BitReader;
	transforms: Transform[] = [];
	seen: BitSet<TransformKind> = 0 as BitSet<TransformKind>;
	tables: int32[] = [];
	tablesEnd: int32 = 0;
	codeLengths: int32[] = zeros32(CACHE_CODES + (1 << MAX_CACHE_BITS));
	sorted: int32[] = zeros32(CACHE_CODES + (1 << MAX_CACHE_BITS));

	constructor(bytes: uint8[], start: int32, size: int32) {
		this.br = new BitReader(bytes, start, size, 8);
	}
}
