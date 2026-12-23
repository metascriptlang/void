import { bound } from "./bound";
import { cache } from "./cache";
import { setCapability } from "./calls";
import {
	GL_BACK,
	GL_CCW,
	GL_CULL_FACE,
	GL_CW,
	GL_FRONT,
	GL_POLYGON_OFFSET_FILL,
	GL_STENCIL_TEST,
} from "./constants";
import { StencilFace } from "./conv";
import { pass } from "./passState";
import { PipelineSlot } from "./pipeline";
import {
	applyBlend,
	applyWriteMask,
	setDepthClamp,
	setMultisample,
	setPolygonLine,
	setPrimitiveRestart,
} from "./profile";
import { ShaderSlot } from "./shaderSlot";
import {
	oglCullFace,
	oglDepthFunc,
	oglDepthMask,
	oglFrontFace,
	oglPolygonOffset,
	oglStencilFuncSeparate,
	oglStencilMask,
	oglStencilOpSeparate,
	oglUniform4fv,
} from "./glCalls";

export function applyTargetRows(ref shader: ShaderSlot): void {
	const height = pass.swapchain ? pass.height : 0;
	if (shader.rows == -1 || shader.rowsHeight == height) { return; }
	shader.rowsHeight = height;
	let rows: float32[4] = [pass.swapchain ? 1.0 : -1.0, height as float32, 0.0, 0.0];
	oglUniform4fv(shader.rows, 1, rows[0], 0);
}

export function applyRasterState(pipeline: PipelineSlot): void {
	if (pipeline.stripRestart != cache.primitiveRestart) {
		cache.primitiveRestart = pipeline.stripRestart;
		setPrimitiveRestart(cache.primitiveRestart);
	}
	if (pipeline.cullFace != cache.cullFace) {
		cache.cullFace = pipeline.cullFace;
		setCapability(GL_CULL_FACE, cache.cullFace != 0);
		if (cache.cullFace != 0) { oglCullFace(cache.cullFace); }
	}
	const face = pass.swapchain == (pipeline.frontFace == GL_CCW) ? GL_CCW : GL_CW;
	if (face != cache.frontFace) {
		cache.frontFace = face;
		oglFrontFace(face);
	}
	if (pipeline.unclippedDepth != cache.depthClamp) {
		cache.depthClamp = pipeline.unclippedDepth;
		setDepthClamp(cache.depthClamp);
	}
	if (pipeline.wireframe != cache.wireframe) {
		cache.wireframe = pipeline.wireframe;
		setPolygonLine(cache.wireframe);
	}
	if (pipeline.sampleCount != cache.sampleCount) {
		cache.sampleCount = pipeline.sampleCount;
		setMultisample(cache.sampleCount);
	}
}

export function applyDepthState(pipeline: PipelineSlot): void {
	if (pipeline.depthCompare != cache.depthCompare) {
		cache.depthCompare = pipeline.depthCompare;
		oglDepthFunc(cache.depthCompare);
	}
	if (pipeline.depthWrite != cache.depthWrite) {
		cache.depthWrite = pipeline.depthWrite;
		oglDepthMask(cache.depthWrite ? 1 : 0);
	}
	const slope = pipeline.depthSlope;
	const units = pipeline.depthBias as float64;
	if (slope != cache.offsetFactor || units != cache.offsetUnits) {
		cache.offsetFactor = slope;
		cache.offsetUnits = units;
		oglPolygonOffset(slope, units);
	}
	const offset = slope != 0 || units != 0;
	if (offset != cache.polygonOffset) {
		cache.polygonOffset = offset;
		setCapability(GL_POLYGON_OFFSET_FILL, offset);
	}
}

export function applyStencilState(pipeline: PipelineSlot): void {
	if (pipeline.stencil != cache.stencilEnabled) {
		cache.stencilEnabled = pipeline.stencil;
		setCapability(GL_STENCIL_TEST, cache.stencilEnabled);
	}
	if (!pipeline.stencil) { return; }
	if (pipeline.stencilWriteMask != cache.stencilMask) {
		cache.stencilMask = pipeline.stencilWriteMask;
		oglStencilMask(cache.stencilMask);
	}
	applyStencilFaces(pipeline);
	const front: Borrow<StencilFace> = pipeline.stencilFront;
	const back: Borrow<StencilFace> = pipeline.stencilBack;
	oglStencilOpSeparate(GL_FRONT, front.failOp, front.depthFailOp, front.passOp);
	oglStencilOpSeparate(GL_BACK, back.failOp, back.depthFailOp, back.passOp);
}

export function applyStencilFaces(pipeline: PipelineSlot): void {
	const reference = bound.stencilReference;
	oglStencilFuncSeparate(
		GL_FRONT,
		pipeline.stencilFront.compare,
		reference,
		pipeline.stencilReadMask,
	);
	oglStencilFuncSeparate(
		GL_BACK,
		pipeline.stencilBack.compare,
		reference,
		pipeline.stencilReadMask,
	);
}

export function applyBlendState(pipeline: PipelineSlot): void {
	for (let i = 0; i < pipeline.colorCount; i++) {
		applyBlend(i, pipeline.blends[i], cache.blends[i]);
		if (pipeline.writeMasks[i] != cache.writeMasks[i]) {
			cache.writeMasks[i] = pipeline.writeMasks[i];
			applyWriteMask(i, cache.writeMasks[i]);
		}
		cache.blends[i] = pipeline.blends[i];
	}
}
