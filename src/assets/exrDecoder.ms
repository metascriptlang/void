// The OpenEXR decoder an app turns on with useExr (exr.ms), so one that loads no such picture links none.

import { FloatPixels } from "./imageTypes";

export type ExrDecoder = Sendable<(bytes: Readonly<Span<uint8>>) => Result<FloatPixels, string>>;

let decoder: ExrDecoder | null = null;

export function decodeExrWith(decode: ExrDecoder): void { decoder = decode; }

export function exrDecoder(): ExrDecoder | null { return decoder; }
