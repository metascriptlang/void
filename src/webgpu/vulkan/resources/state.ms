import { FormatInfo } from "../conv";
import { DescriptorCache, newDescriptorCache } from "../descriptor";
import { MemoryAllocation, MemoryAllocator, MemoryDevice } from "../memory";
import { CommandQueue, closedQueue } from "../queue";
import { BufferRest, StateTracker, TextureRest, newTracker } from "../tracker";
import { ScreenTurn, UPRIGHT } from "../turn";

export const FRAME_SLOTS: uint64 = 2;

export struct BufferNative {
	native: uint64;
	rest: BufferRest;
	memory: MemoryAllocation;
	lastUse: uint64;
	slice: uint64;
}

export struct TextureNative {
	native: uint64;
	info: FormatInfo;
	rest: TextureRest;
	memory: MemoryAllocation;
}

export struct ViewNative {
	native: uint64;
	binding: uint64;
}

export enum RetiredKind {
	Buffer,
	Image,
	View,
	Sampler,
	Page,
	Shader,
	Pipeline,
	QueryPool,
}

export struct UploadPage {
	native: uint64;
	memory: MemoryAllocation;
	next: uint64;
}

export struct Retired {
	serial: uint64;
	kind: RetiredKind;
	native: uint64;
	memory: MemoryAllocation;
}

struct CanvasExtent {
	width: int32;
	height: int32;
}

export struct VulkanResources {
	memory: MemoryAllocator;
	tracker: StateTracker;
	queue: StateTracker;
	descriptors: DescriptorCache;
	buffers: Vec<BufferNative>;
	textures: Vec<TextureNative>;
	views: Vec<ViewNative>;
	samplers: Vec<uint64>;
	retired: Vec<Retired>;
	freePages: Vec<UploadPage>;
	page: UploadPage;
	depthStencil: int32;
	acquired: uint64;
	adopted: uint64;
	submitted: uint64;
	swapchainColor: uint32;
	swapchainDepth: uint32;
	swapchainDepthView: uint32;
	canvasMsaa: TextureNative;
	canvasMsaaView: uint64;
	canvasExtent: CanvasExtent;
	canvasTurn: int32;
	passTurn: ScreenTurn;
	frames: uint64;
	slotSerials: Vec<uint64>;
	slotReady: boolean;
	commandQueue: CommandQueue;
}

export const NO_ALLOCATION: MemoryAllocation = {
	memory: 0,
	mapped: 0,
	offset: 0,
	size: 0,
	typeIndex: -1,
	group: -1,
	slot: -1,
	node: 0,
};

export const NO_PAGE: UploadPage = { native: 0, memory: NO_ALLOCATION, next: 0 };
export const NO_BUFFER: BufferNative = { native: 0, rest: { stages: 0, access: 0 }, memory: NO_ALLOCATION, lastUse: 0, slice: 0 };

export const NO_TEXTURE: TextureNative = {
	native: 0,
	info: { native: 0, texelBytes: 0, aspect: 0, depth: false },
	rest: { stages: 0, access: 0, layout: 0, aspect: 0 },
	memory: NO_ALLOCATION,
};

export const NO_VIEW: ViewNative = { native: 0, binding: 0 };

export function resourcesOn(device: MemoryDevice, depthStencil: int32): VulkanResources {
	return {
		memory: MemoryAllocator.forDevice(device),
		tracker: newTracker(),
		queue: newTracker(),
		descriptors: newDescriptorCache(),
		buffers: [NO_BUFFER],
		textures: [NO_TEXTURE],
		views: [NO_VIEW],
		samplers: [0],
		retired: [],
		freePages: [],
		page: NO_PAGE,
		depthStencil: depthStencil,
		acquired: 0,
		adopted: 0,
		submitted: 0,
		swapchainColor: 0,
		swapchainDepth: 0,
		swapchainDepthView: 0,
		canvasMsaa: NO_TEXTURE,
		canvasMsaaView: 0,
		canvasExtent: { width: 0, height: 0 },
		canvasTurn: 0,
		passTurn: UPRIGHT,
		frames: 0,
		slotSerials: [0, 0],
		slotReady: false,
		commandQueue: closedQueue(),
	};
}
