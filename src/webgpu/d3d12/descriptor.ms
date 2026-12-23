export {
	DescriptorRing,
	DescriptorStats,
	RING_FULL,
	allocate,
	newRing,
	reclaim,
} from "./descriptor/visibleHeap.ms";
export {
	Descriptors,
	SamplerKey,
	ViewNative,
	attachmentHandle,
	beginFrame,
	closeDescriptors,
	closedDescriptors,
	openDescriptors,
	samplerHandle,
	stats,
	viewHandle,
} from "./descriptor/state.ms";
export {
	depthStencilHandle,
	freeAttachment,
	makeAttachment,
	renderTargetHandle,
} from "./descriptor/attachment.ms";
export { createView, destroyView } from "./descriptor/view.ms";
export { createSampler, destroySampler, samplerKeyOf } from "./descriptor/sampler.ms";
export {
	NO_LAYOUT,
	PipelineLayout,
	RootTable,
	RootUniform,
	SerializedRoot,
	ShaderLayout,
	TableSlot,
	createPipelineLayout,
	serializeRootSignature,
	shaderLayout,
} from "./descriptor/rootSignature.ms";
export { TableEntries, createGroup, destroyGroup, tableEntries } from "./descriptor/bindGroup.ms";
export { applyBindings, setGroup } from "./descriptor/applyBindings.ms";
