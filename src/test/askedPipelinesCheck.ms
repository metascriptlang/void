import { GPURenderPipelineDescriptor } from "../webgpu/types.ms";
import { allocate, release, shaderRecords, store } from "../webgpu/pool.ms";
import {
	answerPipeline, dropPipelines, giveUpPipeline, mostCompiling, pipelineWaits, queuePipeline, startWaiting,
} from "../webgpu/askedPipelines.ms";

let started: Vec<int32> = [];

function start(ticket: int32, _descriptor: GPURenderPipelineDescriptor): void { started.push(ticket); }

function module(): uint32 {
	const id = allocate(shaderRecords);
	store(shaderRecords, { id: id });
	return id;
}

function asked(count: int32, shader: uint32): int32[] {
	let descriptor: GPURenderPipelineDescriptor = { label: "asked" };
	descriptor.vertex.module.id = shader;
	let tickets: int32[] = [];
	for (let i = 0; i < count; i++) { tickets.push(queuePipeline(descriptor)); }
	return tickets;
}

test "each compile that ends lets the oldest that waits start" {
	started = [];
	const tickets = asked(4, module());
	startWaiting(2, start);
	assert started.length == 2 && started[0] == tickets[0] && started[1] == tickets[1];
	assert answerPipeline(tickets[1]);
	startWaiting(2, start);
	assert started.length == 3 && started[2] == tickets[2];
	assert !pipelineWaits(tickets[1]) && pipelineWaits(tickets[0]) && pipelineWaits(tickets[3]);
	dropPipelines();
}

test "one a draw made in place is not compiled when it waits, and holds its place when it compiles" {
	started = [];
	const tickets = asked(4, module());
	startWaiting(1, start);
	giveUpPipeline(tickets[0]);
	giveUpPipeline(tickets[1]);
	startWaiting(1, start);
	assert started.length == 1 && !pipelineWaits(tickets[0]) && !pipelineWaits(tickets[1]);
	assert !answerPipeline(tickets[0]);
	startWaiting(1, start);
	assert started.length == 2 && started[1] == tickets[2];
	dropPipelines();
}

test "nothing waits for a module or a device that is gone" {
	started = [];
	const gone = module();
	const lost = asked(1, gone);
	store(shaderRecords, { id: 0 });
	release(shaderRecords, gone);
	const kept = asked(1, module());
	startWaiting(4, start);
	assert started.length == 1 && started[0] == kept[0] && !pipelineWaits(lost[0]);
	dropPipelines();
	assert !pipelineWaits(kept[0]) && !answerPipeline(kept[0]);
	const next = asked(1, module());
	startWaiting(1, start);
	assert started.length == 2 && started[1] == next[0];
	dropPipelines();
}

test "a browser compiles between 4 and 32 at once" {
	assert mostCompiling(2) == 4 && mostCompiling(12) == 12 && mostCompiling(64) == 32;
}
