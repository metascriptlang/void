export type WGPUAddressMode = distinct int32;
export type WGPUBlendFactor = distinct int32;
export type WGPUBlendOperation = distinct int32;
export type WGPUBufferBindingType = distinct int32;
export type WGPUCompareFunction = distinct int32;
export type WGPUCullMode = distinct int32;
export type WGPUFeatureName = distinct int32;
export type WGPUFilterMode = distinct int32;
export type WGPUFrontFace = distinct int32;
export type WGPUIndexFormat = distinct int32;
export type WGPULoadOp = distinct int32;
export type WGPUMipmapFilterMode = distinct int32;
export type WGPUPrimitiveTopology = distinct int32;
export type WGPUSamplerBindingType = distinct int32;
export type WGPUStencilOperation = distinct int32;
export type WGPUStorageTextureAccess = distinct int32;
export type WGPUStoreOp = distinct int32;
export type WGPUTextureAspect = distinct int32;
export type WGPUTextureDimension = distinct int32;
export type WGPUTextureFormat = distinct int32;
export type WGPUTextureSampleType = distinct int32;
export type WGPUTextureViewDimension = distinct int32;
export type WGPUVertexFormat = distinct int32;
export type WGPUVertexStepMode = distinct int32;

@delegate export function `==`(
	this a: WGPUTextureViewDimension,
	b: WGPUTextureViewDimension,
): boolean;
