import { Atomic } from "std/atomic";
import { vulkanRenderPipelineWarm, vulkanWarmGeneration, vulkanWarmStop } from "./vulkan.h";

@passC("-I../../../deps/vulkan-headers/include");

// What vkCreateGraphicsPipelines reads: handles and plain words, so a thread needs no table of the backend.
export struct PipelineWords {
	layout: uint64;
	renderPass: uint64;
	vertexModule: uint64;
	vertexEntry: string;
	fragmentModule: uint64;
	fragmentEntry: string;
	state: Vec<uint32>;
	vertex: Vec<uint32>;
	bufferCount: uint32;
	attributeCount: uint32;
	targets: Vec<uint32>;
	targetCount: uint32;
	depthBiasSlope: float32;
	depthBiasClamp: float32;
}

const TICKET_SLOTS: int32 = 256;

struct TicketSlot { newest: Atomic<int32>; }

struct CompileJobs { running: Atomic<int32>; }

// The newest ticket compiled in each slot. One that a later ticket's slot covers reads as compiled, so its draw makes it in place.
let compiled: TicketSlot[256];
let givenUp: int32 = 0;
let issued: int32 = 0;
let jobs: CompileJobs;

function warm(generation: uint32, words: Readonly<PipelineWords>): void {
	vulkanRenderPipelineWarm(
		generation,
		words.layout,
		words.renderPass,
		words.vertexModule,
		words.vertexEntry,
		words.fragmentModule,
		words.fragmentEntry,
		words.state[0],
		words.vertex[0],
		words.bufferCount,
		words.attributeCount,
		words.targets[0],
		words.targetCount,
		words.depthBiasSlope,
		words.depthBiasClamp,
	);
}

struct Asked {
	ticket: int32;
	words: PipelineWords;
}

let waiting: Asked[] = [];

// One job for the batch, first asked first compiled, as Filament's one compiler thread
// (VulkanPipelineCache.cpp:219-232 @0c00399): more jobs bring the first picture later (docs/GPU.md, void2d asks).
// Not an actor: one the drawing thread makes runs only when that thread yields.
async function compileWaiting(): Promise<void> {
	const generation = vulkanWarmGeneration();
	const batch = [...waiting];
	waiting = [];
	await spawn((): void => {
		for (const asked of batch) {
			warm(generation, asked.words);
			compiled[asked.ticket % TICKET_SLOTS].newest.store(asked.ticket);
		}
		const _running: int32 = jobs.running.fetchSub(1);
	}, { move: [batch] });
}

export function askPipeline(words: PipelineWords): int32 {
	issued++;
	waiting.push({ ticket: issued, words: words });
	return issued;
}

export function compileJobs(): int32 { return jobs.running.load(); }

// While a job compiles, what waits is left for the next call, so tickets reach a slot in order.
export function startAskedPipelines(): void {
	if (waiting.length == 0 || compileJobs() > 0) { return; }
	const _running: int32 = jobs.running.fetchAdd(1);
	compileWaiting();
}

// Starts what nobody started yet, so a wait that asks again always ends.
export function pipelineWaits(ticket: int32): boolean {
	if (ticket <= givenUp) { return false; }
	startAskedPipelines();
	return ticket > compiled[ticket % TICKET_SLOTS].newest.load();
}

// Before a handle a waiting pipeline names is destroyed: whatever is still waiting is given up, so
// its draw makes it in place.
export function giveUpPipelines(): void {
	if (givenUp == issued) { return; }
	waiting = [];
	vulkanWarmStop();
	givenUp = issued;
}
