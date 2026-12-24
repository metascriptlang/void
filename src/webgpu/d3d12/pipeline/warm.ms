import { Atomic } from "std/atomic";
import {
	dx12Release, dx12RenderPipelineWarm, dx12WarmBegin, dx12WarmEnd, dx12WarmGeneration, dx12WarmStop,
} from "../d3d12.h";
import { RenderWords } from "./create.ms";

// What ID3D12Device::CreateGraphicsPipelineState reads, held by the thread that compiles it.
export struct PipelineParts {
	device: uint64;
	// Released once compiled: the pipeline holds its own reference.
	signature: uint64;
	vertex: Vec<uint8>;
	pixel: Vec<uint8>;
	words: RenderWords;
}

const TICKET_SLOTS: int32 = 256;

struct AskedPipeline {
	ticket: int32;
	parts: PipelineParts;
}

// `newest` is the ticket whose pipeline `made` holds, 0 while the compiling thread changes them. A
// ticket whose slot a later one covers reads as compiled, so its draw makes it in place.
struct TicketSlot {
	newest: Atomic<int32>;
	made: Atomic<uint64>;
}

let slots: TicketSlot[256];
let issued: int32 = 0;
let givenUp: int32 = 0;
let waiting: AskedPipeline[] = [];

function warm(generation: uint32, ticket: int32, parts: Readonly<PipelineParts>): void {
	const made: uint64 = dx12RenderPipelineWarm(
		generation,
		parts.device,
		parts.signature,
		parts.vertex[0],
		parts.vertex.length as uint64,
		parts.pixel[0],
		parts.pixel.length as uint64,
		parts.words.elements[0],
		parts.words.elementCount as uint32,
		parts.words.targets[0],
		parts.words.targetCount as uint32,
		parts.words.state[0],
		parts.words.depthBiasSlope,
		parts.words.depthBiasClamp,
	);
	dx12Release(parts.signature);
	const slot: int32 = ticket % TICKET_SLOTS;
	slots[slot].newest.store(0);
	dx12Release(slots[slot].made.exchange(made));
	slots[slot].newest.store(ticket);
	if (dx12WarmGeneration() != generation) { dx12Release(slots[slot].made.exchange(0)); }
}

// One job for the batch, first asked first compiled (vulkan/warmPipelines.ms), so tickets reach a slot in order.
async function compileWaiting(): Promise<void> {
	const generation = dx12WarmGeneration();
	const batch = [...waiting];
	waiting = [];
	await spawn((): void => {
		for (const asked of batch) { warm(generation, asked.ticket, asked.parts); }
		dx12WarmEnd();
	}, { move: [batch] });
}

export function askPipeline(parts: PipelineParts): int32 {
	issued++;
	waiting.push({ ticket: issued, parts: parts });
	return issued;
}

// While a job compiles, what waits is left for the next call.
export function startAskedPipelines(): void {
	if (waiting.length > 0 && dx12WarmBegin() != 0) { compileWaiting(); }
}

// Starts what nobody started yet, so a wait that asks again always ends.
export function pipelineWaits(ticket: int32): boolean {
	if (ticket <= givenUp) { return false; }
	startAskedPipelines();
	return ticket > slots[ticket % TICKET_SLOTS].newest.load();
}

// The pipeline `ticket` compiled, for the caller to own: 0 when there is none, or no longer.
export function takePipeline(ticket: int32): uint64 {
	if (ticket <= givenUp) { return 0; }
	const queued = waiting.findIndex((asked) => asked.ticket == ticket);
	if (queued >= 0) {
		dx12Release(waiting[queued].parts.signature);
		waiting.splice(queued, 1);
		return 0;
	}
	const slot: int32 = ticket % TICKET_SLOTS;
	if (slots[slot].newest.load() != ticket) { return 0; }
	const made: uint64 = slots[slot].made.exchange(0);
	if (slots[slot].newest.load() == ticket) { return made; }
	dx12Release(made);
	return 0;
}

// Before the device goes: whatever is still waiting is given up, and what nobody took is released.
export function giveUpPipelines(): void {
	for (const asked of waiting) { dx12Release(asked.parts.signature); }
	waiting = [];
	dx12WarmStop();
	givenUp = issued;
	for (let slot = 0; slot < TICKET_SLOTS; slot++) { dx12Release(slots[slot].made.exchange(0)); }
}
