// What the door answers for a GPU object: the device's pool id, 0 for none. Each kind has a type of
// its own, because the first object of every kind has the same id, so a live check passes a swap.

export type ImageId = uint32 & { __brand: "ImageId" };
export type ImageViewId = uint32 & { __brand: "ImageViewId" };
export type SamplerId = uint32 & { __brand: "SamplerId" };
export type BufferId = uint32 & { __brand: "BufferId" };

export const NO_IMAGE: ImageId = 0 as ImageId;
export const NO_VIEW: ImageViewId = 0 as ImageViewId;
export const NO_SAMPLER: SamplerId = 0 as SamplerId;
export const NO_BUFFER: BufferId = 0 as BufferId;
