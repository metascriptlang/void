// A shelf-packing atlas allocator that frees each allocation and coalesces empty shelves: a port
// of etagere's AtlasAllocator (nical/etagere 10672e1fff2f, src/allocator.rs) with its default
// options (one column, alignment 1, horizontal shelves).

import { stop } from "./stop";

const NONE: int32 = -1;
const SHELF_SPLIT_THRESHOLD: int32 = 8;
const ITEM_SPLIT_THRESHOLD: int32 = 8;

struct Shelf {
	x: int32;
	y: int32;
	height: int32;
	prev: int32;
	next: int32;
	firstItem: int32;
	firstUnallocated: int32;
	isEmpty: boolean;
}

struct Item {
	x: int32;
	width: int32;
	prev: int32;
	next: int32;
	prevUnallocated: int32;
	nextUnallocated: int32;
	shelf: int32;
	allocated: boolean;
	generation: int32;
}

export struct ShelfAllocation {
	id: int32;
	generation: int32;
	x: int32;
	y: int32;
	width: int32;
	height: int32;
}

export interface ShelfAtlas {
	width: int32;
	height: int32;
	shelves: Vec<Shelf>;
	items: Vec<Item>;
	firstShelf: int32;
	freeItems: int32;
	freeShelves: int32;
	allocatedSpace: int32;
}

function refuse(what: string): never {
	stop(`shelf atlas: ${what}`);
}

export function create(this typeof ShelfAtlas, width: int32, height: int32): ShelfAtlas {
	if (width <= 0 || height <= 0) { refuse(`a ${width}x${height} atlas has no area`); }
	const atlas: ShelfAtlas = {
		width: width, height: height, shelves: new Array(0), items: new Array(0), firstShelf: 0,
		freeItems: NONE, freeShelves: NONE, allocatedSpace: 0,
	};
	atlas.clear();
	return atlas;
}

export function clear(this atlas: ShelfAtlas): void {
	atlas.shelves = new Array(0);
	atlas.items = new Array(0);
	atlas.shelves.push({
		x: 0, y: 0, height: atlas.height, prev: NONE, next: NONE, firstItem: 0, firstUnallocated: 0,
		isEmpty: true,
	});
	atlas.items.push({
		x: 0, width: atlas.width, prev: NONE, next: NONE, prevUnallocated: NONE,
		nextUnallocated: NONE, shelf: 0, allocated: false, generation: 1,
	});
	atlas.firstShelf = 0;
	atlas.freeItems = NONE;
	atlas.freeShelves = NONE;
	atlas.allocatedSpace = 0;
}

function shelfHeight(size: int32, atlasHeight: int32): int32 {
	let alignment: int32 = 64;
	if (size <= 31) {
		alignment = 8;
	} else if (size <= 127) {
		alignment = 16;
	} else if (size <= 511) {
		alignment = 32;
	}
	const rem: int32 = size % alignment;
	if (rem == 0) { return size; }
	const adjusted: int32 = size + alignment - rem;
	return adjusted > atlasHeight ? size : adjusted;
}

function addItem(atlas: ShelfAtlas, item: Item): int32 {
	if (atlas.freeItems != NONE) {
		const idx: int32 = atlas.freeItems;
		atlas.freeItems = atlas.items[idx].next;
		atlas.items[idx] = { ...item, generation: atlas.items[idx].generation + 1 };
		return idx;
	}
	atlas.items.push(item);
	return (atlas.items.length as int32) - 1;
}

function addShelf(atlas: ShelfAtlas, shelf: Shelf): int32 {
	if (atlas.freeShelves != NONE) {
		const idx: int32 = atlas.freeShelves;
		atlas.freeShelves = atlas.shelves[idx].next;
		atlas.shelves[idx] = shelf;
		return idx;
	}
	atlas.shelves.push(shelf);
	return (atlas.shelves.length as int32) - 1;
}

function removeItem(atlas: ShelfAtlas, idx: int32): void {
	atlas.items[idx].next = atlas.freeItems;
	atlas.freeItems = idx;
}

function removeShelf(atlas: ShelfAtlas, idx: int32): void {
	removeItem(atlas, atlas.shelves[idx].firstItem);
	atlas.shelves[idx].next = atlas.freeShelves;
	atlas.freeShelves = idx;
}

// AtlasAllocator::allocate: null when no shelf has room.
export function allocate(
	this atlas: ShelfAtlas,
	requestWidth: int32,
	requestHeight: int32,
): ShelfAllocation | null {
	if (requestWidth <= 0 || requestHeight <= 0) { return null; }
	if (requestWidth > atlas.width || requestHeight > atlas.height) { return null; }
	let width: int32 = requestWidth;
	let height: int32 = shelfHeight(requestHeight, atlas.height);
	const badFitThreshold: int32 = height + height / 2;
	let selectedShelfHeight: int32 = 0x7FFFFFFF;
	let selectedShelf: int32 = NONE;
	let selectedItem: int32 = NONE;
	let shelfIdx: int32 = atlas.firstShelf;
	while (shelfIdx != NONE) {
		const shelf: Shelf = atlas.shelves[shelfIdx];
		if (shelf.height < height || shelf.height >= selectedShelfHeight) {
			shelfIdx = shelf.next;
			continue;
		}
		const badFit: boolean = !shelf.isEmpty && shelf.height > badFitThreshold;
		if (badFit && selectedShelf != NONE) {
			shelfIdx = shelf.next;
			continue;
		}
		let itemIdx: int32 = shelf.firstUnallocated;
		while (itemIdx != NONE) {
			const item: Item = atlas.items[itemIdx];
			if (!item.allocated && item.width >= width) { break; }
			itemIdx = item.nextUnallocated;
		}
		if (itemIdx != NONE) {
			selectedShelf = shelfIdx;
			selectedItem = itemIdx;
			if (!badFit) { selectedShelfHeight = shelf.height; }
			if (shelf.height == height) { break; }
		}
		shelfIdx = shelf.next;
	}
	if (selectedShelf == NONE) { return null; }

	const chosen: Shelf = atlas.shelves[selectedShelf];
	if (chosen.isEmpty) { atlas.shelves[selectedShelf].isEmpty = false; }
	if (chosen.isEmpty && chosen.height > height + SHELF_SPLIT_THRESHOLD) {
		const newShelf: int32 = addShelf(atlas, {
			x: chosen.x, y: chosen.y + height, height: chosen.height - height, prev: selectedShelf,
			next: chosen.next, firstItem: NONE, firstUnallocated: NONE, isEmpty: true,
		});
		const newItem: int32 = addItem(atlas, {
			x: chosen.x, width: atlas.width, prev: NONE, next: NONE, prevUnallocated: NONE,
			nextUnallocated: NONE, shelf: newShelf, allocated: false, generation: 1,
		});
		atlas.shelves[newShelf].firstItem = newItem;
		atlas.shelves[newShelf].firstUnallocated = newItem;
		const next: int32 = atlas.shelves[selectedShelf].next;
		atlas.shelves[selectedShelf].height = height;
		atlas.shelves[selectedShelf].next = newShelf;
		if (next != NONE) { atlas.shelves[next].prev = newShelf; }
	} else {
		height = chosen.height;
	}

	const item: Item = atlas.items[selectedItem];
	if (item.width - width > ITEM_SPLIT_THRESHOLD) {
		const newItem: int32 = addItem(atlas, {
			x: item.x + width, width: item.width - width, prev: selectedItem, next: item.next,
			prevUnallocated: item.prevUnallocated, nextUnallocated: item.nextUnallocated,
			shelf: item.shelf, allocated: false, generation: 1,
		});
		atlas.items[selectedItem].width = width;
		atlas.items[selectedItem].next = newItem;
		if (item.next != NONE) { atlas.items[item.next].prev = newItem; }
		if (atlas.shelves[selectedShelf].firstUnallocated == selectedItem) {
			atlas.shelves[selectedShelf].firstUnallocated = newItem;
		}
		if (item.prevUnallocated != NONE) {
			atlas.items[item.prevUnallocated].nextUnallocated = newItem;
		}
		if (item.nextUnallocated != NONE) {
			atlas.items[item.nextUnallocated].prevUnallocated = newItem;
		}
	} else {
		if (atlas.shelves[selectedShelf].firstUnallocated == selectedItem) {
			atlas.shelves[selectedShelf].firstUnallocated = item.nextUnallocated;
		}
		if (item.prevUnallocated != NONE) {
			atlas.items[item.prevUnallocated].nextUnallocated = item.nextUnallocated;
		}
		if (item.nextUnallocated != NONE) {
			atlas.items[item.nextUnallocated].prevUnallocated = item.prevUnallocated;
		}
		width = item.width;
	}
	atlas.items[selectedItem].allocated = true;
	atlas.allocatedSpace += width * height;
	return {
		id: selectedItem, generation: atlas.items[selectedItem].generation, x: item.x, y: chosen.y,
		width: width, height: height,
	};
}

// AtlasAllocator::deallocate.
export function deallocate(this atlas: ShelfAtlas, id: int32, generation: int32): void {
	if (id < 0 || id >= (atlas.items.length as int32)) { refuse(`no allocation ${id}`); }
	const freed: Item = atlas.items[id];
	if (!freed.allocated || freed.generation != generation) {
		refuse(`allocation ${id} generation ${generation} is not live`);
	}
	let prev: int32 = freed.prev;
	let next: int32 = freed.next;
	let width: int32 = freed.width;
	const shelf: int32 = freed.shelf;
	atlas.items[id].allocated = false;
	atlas.allocatedSpace -= width * atlas.shelves[shelf].height;

	if (next != NONE && !atlas.items[next].allocated) {
		const nextNext: int32 = atlas.items[next].next;
		const nextWidth: int32 = atlas.items[next].width;
		const nextUnallocated: int32 = atlas.items[next].nextUnallocated;
		const prevUnallocated: int32 = atlas.items[next].prevUnallocated;
		if (atlas.shelves[shelf].firstUnallocated == next) {
			atlas.shelves[shelf].firstUnallocated = nextUnallocated;
		}
		if (prevUnallocated != NONE) {
			atlas.items[prevUnallocated].nextUnallocated = nextUnallocated;
		}
		if (nextUnallocated != NONE) {
			atlas.items[nextUnallocated].prevUnallocated = prevUnallocated;
		}
		atlas.items[id].next = nextNext;
		atlas.items[id].width += nextWidth;
		width = atlas.items[id].width;
		if (nextNext != NONE) { atlas.items[nextNext].prev = id; }
		removeItem(atlas, next);
		next = nextNext;
	}

	if (prev != NONE && !atlas.items[prev].allocated) {
		atlas.items[prev].next = next;
		atlas.items[prev].width += width;
		if (next != NONE) { atlas.items[next].prev = prev; }
		removeItem(atlas, id);
		prev = atlas.items[prev].prev;
	} else {
		const first: int32 = atlas.shelves[shelf].firstUnallocated;
		if (first != NONE) { atlas.items[first].prevUnallocated = id; }
		atlas.items[id].nextUnallocated = first;
		atlas.items[id].prevUnallocated = NONE;
		atlas.shelves[shelf].firstUnallocated = id;
	}

	if (prev == NONE && next == NONE) {
		atlas.shelves[shelf].isEmpty = true;
		const x: int32 = atlas.shelves[shelf].x;
		const nextShelf: int32 = atlas.shelves[shelf].next;
		if (
			nextShelf != NONE &&
			atlas.shelves[nextShelf].isEmpty &&
			atlas.shelves[nextShelf].x == x
		) {
			const nextNext: int32 = atlas.shelves[nextShelf].next;
			atlas.shelves[shelf].next = nextNext;
			atlas.shelves[shelf].height += atlas.shelves[nextShelf].height;
			if (nextNext != NONE) { atlas.shelves[nextNext].prev = shelf; }
			removeShelf(atlas, nextShelf);
		}
		const prevShelf: int32 = atlas.shelves[shelf].prev;
		if (
			prevShelf != NONE &&
			atlas.shelves[prevShelf].isEmpty &&
			atlas.shelves[prevShelf].x == x
		) {
			const after: int32 = atlas.shelves[shelf].next;
			atlas.shelves[prevShelf].next = after;
			atlas.shelves[prevShelf].height += atlas.shelves[shelf].height;
			if (after != NONE) { atlas.shelves[after].prev = prevShelf; }
			removeShelf(atlas, shelf);
		}
	}
}

export function isEmpty(this atlas: ShelfAtlas): boolean {
	let idx: int32 = atlas.firstShelf;
	while (idx != NONE) {
		if (!atlas.shelves[idx].isEmpty) { return false; }
		idx = atlas.shelves[idx].next;
	}
	return true;
}
