import { GPUBuffer, GPUBufferMapState } from "./types.ms";

// For the backends whose mapAsync returns with the bytes in reach: a mapped buffer is never pending.
export function mapState(buffer: GPUBuffer): GPUBufferMapState { return "mapped"; }

export function endMap(buffer: GPUBuffer): void {}
