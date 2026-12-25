import {
	DOOR_BUFFER_VERTEX, doorMakeBuffer, doorSubmitFrame, doorUpdateBufferOf, doorUpdateBufferRangeOf,
} from "../gpu/doorGpu.ms";
import { bufferRecords } from "../webgpu/pool.ms";
import { replacesWrittenBytes } from "../webgpu/validate.ms";
import { closeTestDevice, openTestDevice } from "./testDoor";
import { BufferId } from "../gpu/handles";

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	test "a whole update shorter than the last one still replaces the buffer, a range update does not" {
		openTestDevice();
		const buffer: BufferId = doorMakeBuffer(DOOR_BUFFER_VERTEX, [], 32);
		const slot: int32 = bufferRecords.slotIndex(buffer);
		const long: float32[] = [1.0, 2.0, 3.0, 4.0];
		const short: float32[] = [5.0, 6.0];
		assert doorUpdateBufferOf(buffer, long) == 1;
		doorSubmitFrame();
		assert doorUpdateBufferRangeOf(buffer, 0, short) == 1;
		assert !replacesWrittenBytes(slot, 0, 8);
		doorSubmitFrame();
		assert doorUpdateBufferOf(buffer, short) == 1;
		assert replacesWrittenBytes(slot, 0, 8) && !replacesWrittenBytes(slot, 0, 4);
		doorSubmitFrame();
		closeTestDevice();
	}
}
