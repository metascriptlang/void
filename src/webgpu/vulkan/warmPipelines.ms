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

struct Waiting {
	ticket: int32;
	words: PipelineWords;
}

// Pipelines asked for ahead of their draw, made one after another on the pool as Filament's one
// compiler thread makes them (VulkanPipelineCache.cpp:219-232, 346-385 @0c00399). A ticket at or
// under `done` needs no more waiting: its pipeline is in the cache, or was given up.
class WarmQueue {
	waiting: Vec<Waiting> = [];
	issued: int32 = 0;
	done: int32 = 0;
	draining: boolean = false;
}

const queue = new WarmQueue();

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

async function warmOne(next: Waiting): Promise<void> {
	const generation = vulkanWarmGeneration();
	await spawn((): void => warm(generation, next.words));
	if (generation == vulkanWarmGeneration()) { queue.done = next.ticket; }
}

async function drain(): Promise<void> {
	queue.draining = true;
	while (queue.waiting.length > 0) {
		const next = queue.waiting[0];
		queue.waiting.splice(0, 1);
		await warmOne(next);
	}
	queue.draining = false;
}

export function askPipeline(words: PipelineWords): int32 {
	queue.issued++;
	queue.waiting.push({ ticket: queue.issued, words: words });
	if (!queue.draining) { drain(); }
	return queue.issued;
}

export function pipelineWaits(ticket: int32): boolean { return ticket > queue.done; }

// Before a handle a waiting pipeline names is destroyed: whatever is still waiting is given up, so
// its draw makes it in place.
export function giveUpPipelines(): void {
	if (queue.done == queue.issued) { return; }
	queue.waiting = [];
	vulkanWarmStop();
	queue.done = queue.issued;
}
