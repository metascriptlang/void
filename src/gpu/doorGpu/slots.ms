export const DOOR_UNIFORM_SLOTS: int32 = 8;
export const DOOR_VIEW_SLOTS: int32 = 19;
export const DOOR_SAMPLER_SLOTS: int32 = 16;
export const DOOR_SAMPLER_BINDING_BASE: int32 = 32;
export const DOOR_MAX_COLOR_ATTACHMENTS: int32 = 4;

@inline export function slotBit(slot: int32): uint32 { return (1 as uint32) << (slot as uint32); }

@inline export function readsSlot(mask: uint32, slot: int32): boolean {
	return (mask & slotBit(slot)) != 0;
}
