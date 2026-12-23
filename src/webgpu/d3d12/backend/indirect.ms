import { dx12CommandSignatureCreate, dx12Release } from "../d3d12.h";
import { GPU_DRAW_INDEXED_INDIRECT_STRIDE } from "../../types.ms";
import { commanded, device } from "./device.ms";

const ARGUMENT_DRAW_INDEXED: int32 = 1;
const ARGUMENT_DISPATCH: int32 = 2;
const DISPATCH_INDIRECT_STRIDE: uint32 = 12;

export let drawIndexedSignature: uint64 = 0;
export let dispatchSignature: uint64 = 0;

export function openSignatures(): void {
	drawIndexedSignature = commandSignature(
		ARGUMENT_DRAW_INDEXED,
		GPU_DRAW_INDEXED_INDIRECT_STRIDE as uint32,
	);
	dispatchSignature = commandSignature(ARGUMENT_DISPATCH, DISPATCH_INDIRECT_STRIDE);
}

function commandSignature(argument: int32, stride: uint32): uint64 {
	let signature: uint64 = 0;
	commanded(dx12CommandSignatureCreate(device, argument, stride, signature));
	return signature;
}

export function closeSignatures(): void {
	dx12Release(drawIndexedSignature);
	dx12Release(dispatchSignature);
	drawIndexedSignature = 0;
	dispatchSignature = 0;
}
