import { dx12CommandSignatureCreate, dx12Release } from "../d3d12.h";
import { GPU_DRAW_INDEXED_INDIRECT_STRIDE } from "../../types.ms";
import { commanded, device } from "./device.ms";

const DISPATCH_INDIRECT_STRIDE: uint32 = 12;

enum IndirectArgument {
	DrawIndexed = 1,
	Dispatch = 2,
}

export let drawIndexedSignature: uint64 = 0;
export let dispatchSignature: uint64 = 0;

export function openSignatures(): void {
	drawIndexedSignature = commandSignature(
		IndirectArgument.DrawIndexed,
		GPU_DRAW_INDEXED_INDIRECT_STRIDE as uint32,
	);
	dispatchSignature = commandSignature(IndirectArgument.Dispatch, DISPATCH_INDIRECT_STRIDE);
}

function commandSignature(argument: IndirectArgument, stride: uint32): uint64 {
	let signature: uint64 = 0;
	commanded(dx12CommandSignatureCreate(device, argument as int32, stride, signature));
	return signature;
}

export function closeSignatures(): void {
	dx12Release(drawIndexedSignature);
	dx12Release(dispatchSignature);
	drawIndexedSignature = 0;
	dispatchSignature = 0;
}
