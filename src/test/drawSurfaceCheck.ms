import {
	BINDING_VERTEX_BUFFER,
	BINDING_INDEX_BUFFER,
	BINDING_VIEW,
	BINDING_SAMPLER,
	BINDING_VERTEX_OFFSET,
	BINDING_LENGTH,
	makeVertexBuffer,
	makeIndexBuffer,
	makeIndexBuffer32,
	makeStreamBuffer,
	updateBuffer,
} from "../gpu/draw";
import { NO_BUFFER } from "../gpu/handles";

test "the draw surface binds two vertex buffers, the index buffer, nineteen views, sixteen samplers and the instance offset" {
	assert BINDING_VERTEX_BUFFER == 0;
	assert BINDING_INDEX_BUFFER == 2;
	assert BINDING_VIEW == 3;
	assert BINDING_SAMPLER == BINDING_VIEW + 19;
	assert BINDING_VERTEX_OFFSET == BINDING_SAMPLER + 16;
	assert BINDING_LENGTH == BINDING_VERTEX_OFFSET + 1;
}

test "an empty buffer or update is refused before it reaches sokol" {
	const floats: Vec<float32> = [];
	const shorts: Vec<uint16> = [];
	const words: Vec<uint32> = [];
	assert makeVertexBuffer(floats) == NO_BUFFER;
	assert makeIndexBuffer(shorts) == NO_BUFFER;
	assert makeIndexBuffer32(words) == NO_BUFFER;
	assert makeStreamBuffer(0) == NO_BUFFER;
	assert !updateBuffer(NO_BUFFER, floats);
}
