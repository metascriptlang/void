import { GPUBuffer, GPUQuerySet, GPUQuerySetDescriptor } from "../types.ms";
import { bufferRecords, put, querySetRecords, slotIndex, vacate } from "../pool.ms";
import { occlusionSetId } from "../validate.ms";
import { uploadBytes } from "./buffer";
import { GL_ANY_SAMPLES_PASSED, GL_SAMPLES_PASSED } from "./constants";
import { exactSamples } from "./context";
import { deferGlErrorCheck } from "./errors";
import { stop } from "./stop";
import {
	oglBeginQuery,
	oglCreateQuery,
	oglDeleteQuery,
	oglEndQuery,
	oglQueryCounter,
	oglQueryResult,
} from "./glCalls";

when (webgl2) {
	import { oglQueryAvailable } from "./glCalls";
}

struct QuerySetSlot {
	names: Vec<uint32>;
}

let querySets: Vec<QuerySetSlot> = [{}];

export function createQuerySet(id: uint32, descriptor: GPUQuerySetDescriptor): void {
	let slot: QuerySetSlot = { names: [] };
	for (let i = 0; i < descriptor.count; i++) { slot.names.push(oglCreateQuery()); }
	deferGlErrorCheck("createQuerySet", descriptor.label);
	put(querySets, id, slot);
}

export function destroyQuerySet(querySet: GPUQuerySet): void {
	const index = querySetRecords.slotIndex(querySet.id);
	for (let i = 0; i < querySets[index].names.length; i++) {
		oglDeleteQuery(querySets[index].names[i]);
	}
	vacate(querySets, querySet.id);
}

export function writeTimestamp(querySet: uint32, queryIndex: int32): void {
	const q = querySetRecords.slotIndex(querySet);
	oglQueryCounter(querySets[q].names[queryIndex]);
}

export function resolveQuerySet(
	querySet: GPUQuerySet,
	firstQuery: int32,
	queryCount: int32,
	destination: GPUBuffer,
	destinationOffset: int64,
): void {
	const q = querySetRecords.slotIndex(querySet.id);
	const b = bufferRecords.slotIndex(destination.id);
	let values: Vec<uint64> = new Array(queryCount);
	for (let i = 0; i < queryCount; i++) {
		const name = querySets[q].names[firstQuery + i];
		when (webgl2) {
			if (oglQueryAvailable(name) == 0) {
				stop(
					`resolveQuerySet: query ${firstQuery + i} is not ready, because WebGL2 ` +
						"delivers query results only after the page returns to the event loop: " +
						"resolve it in a later task than the pass that wrote it",
				);
			}
		}
		values[i] = oglQueryResult(name);
	}
	uploadBytes(b, destinationOffset, values);
	deferGlErrorCheck("resolveQuerySet", null);
}

function occlusionTarget(): int32 {
	return exactSamples ? GL_SAMPLES_PASSED : GL_ANY_SAMPLES_PASSED;
}

export function beginOcclusionQuery(queryIndex: int32): void {
	const q = querySetRecords.slotIndex(occlusionSetId());
	oglBeginQuery(occlusionTarget(), querySets[q].names[queryIndex]);
}

export function endOcclusionQuery(): void {
	const q = querySetRecords.slotIndex(occlusionSetId());
	oglEndQuery(occlusionTarget());
}
