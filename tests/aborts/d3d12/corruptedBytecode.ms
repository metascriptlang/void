// expect: ID3D12Device::CreateGraphicsPipelineState returned HRESULT
// expect: for pipeline 'garbage' built from module 'garbage'
import { Vec2f, Vec4f, builtin, vec4f } from "../../../src/shader/std";
import { shaderModule } from "../../../src/shader/program";
import "../../../src/webgpu/device.ms";
import { openTestDevice } from "../../../src/test/testDevice.ms";

struct PointInput {
	position: Vec2f;
}

struct PointVarying {
	@builtin(position) position: Vec4f;
}

function pointVs(input: PointInput): PointVarying {
	return { position: vec4f(input.position.x, input.position.y, 0.0, 1.0) };
}

function constantFs(): Vec4f {
	return vec4f(0.25, 0.5, 0.75, 1.0);
}

shaderModule(constant, pointVs, constantFs);

const device = openTestDevice();
device.createShaderModule(constantModule);
console.log("probe: the control module loaded");
let garbage = constantModule;
garbage.label = "garbage";
for (let i = 0; i < garbage.vertexBytecode.length; i++) { garbage.vertexBytecode[i] = (garbage.vertexBytecode[i] ^ 0xFF) as uint8; }
const corrupted = device.createShaderModule(garbage);
console.log("probe: the corrupted module loaded");
device.createRenderPipeline({
	label: "garbage",
	vertex: { module: corrupted, buffers: [{ arrayStride: 8, attributes: [{ format: "float32x2", offset: 0, shaderLocation: 0 }] }] },
	fragment: { module: corrupted, targets: [{ format: "rgba8unorm" }] },
});
console.log("probe: the corrupted pipeline was created");
