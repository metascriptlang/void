import { MemoryError } from "./error";
import { bit } from "./offsetAllocator";

export enum MemoryProperty {
	DeviceLocal,
	HostVisible,
	HostCoherent,
	HostCached,
	LazilyAllocated,
	Protected,
	DeviceCoherentAmd,
	DeviceUncachedAmd,
	RdmaCapableNv,
}

export enum MemoryKind {
	DeviceLocal,
	WriteMappable,
	ReadMappable,
	LazilyAllocated,
}

export struct MemoryType {
	properties: BitSet<MemoryProperty>;
	heap: int32;
}

export struct DedicatedOwner {
	buffer: uint64;
	image: uint64;
}

export struct OpenedBlock {
	memory: uint64;
	mapped: uint64;
}

export struct MemoryDevice {
	types: Vec<MemoryType>;
	heapSizes: Vec<uint64>;
	nonCoherentAtomSize: uint64;
	maxAllocationCount: uint32;
	openBlock: (typeIndex: int32, size: uint64, owner: DedicatedOwner, map: boolean) => OpenedBlock;
	closeBlock: (memory: uint64) => void;
}

export function memoryPropertiesOf(flags: uint32): BitSet<MemoryProperty> {
	return ((flags & 0x1FF) as uint16) as BitSet<MemoryProperty>;
}

function usable(properties: BitSet<MemoryProperty>): boolean {
	return !properties.has(MemoryProperty.DeviceCoherentAmd) &&
		!properties.has(MemoryProperty.Protected);
}

function required(kind: MemoryKind): BitSet<MemoryProperty> {
	const none = 0 as BitSet<MemoryProperty>;
	return match (kind) {
		MemoryKind.DeviceLocal => none.incl(MemoryProperty.DeviceLocal),
		MemoryKind.WriteMappable => none.incl(MemoryProperty.HostVisible),
		MemoryKind.ReadMappable => none.incl(MemoryProperty.HostVisible),
		MemoryKind.LazilyAllocated => none,
	};
}

function preferred(kind: MemoryKind): Vec<MemoryProperty> {
	return match (kind) {
		MemoryKind.DeviceLocal => [MemoryProperty.DeviceLocal],
		MemoryKind.WriteMappable => [MemoryProperty.HostCoherent],
		MemoryKind.ReadMappable => [MemoryProperty.HostCached],
		MemoryKind.LazilyAllocated => [MemoryProperty.LazilyAllocated, MemoryProperty.DeviceLocal],
	};
}

function betterType(
	this device: MemoryDevice,
	candidate: int32,
	best: int32,
	ranking: Readonly<Span<MemoryProperty>>,
): boolean {
	const has = device.types[candidate].properties;
	const bestHas = device.types[best].properties;
	for (const property of ranking) {
		if (has.has(property) != bestHas.has(property)) { return has.has(property); }
	}
	const heapSize = device.heapSizes[device.types[candidate].heap];
	return heapSize > device.heapSizes[device.types[best].heap];
}

export function selectMemoryType(
	this device: MemoryDevice,
	typeBits: uint32,
	kind: MemoryKind,
): Result<int32, MemoryError> {
	const needs = required(kind);
	const ranking = preferred(kind);
	let best: int32 = -1;
	for (let i: int32 = 0; i < device.types.length; i++) {
		if ((typeBits & bit(i as uint32)) == 0) { continue; }
		const properties = device.types[i].properties;
		if (!needs.isSubsetOf(properties) || !usable(properties)) { continue; }
		if (best < 0 || device.betterType(i, best, ranking)) { best = i; }
	}
	if (best < 0) { return Result.err(MemoryError.NoCompatibleMemory); }
	return Result.ok(best);
}
