import { GPUShaderModuleDescriptor } from "./descriptors.ms";

// What one stage of a program reads and writes when a CPU build (-d:voidCpu) runs it as a function
// that src/shader/printCpu.ms makes from the shader IR.
export class GPUCpuStage {
	// Four floats a shader location.
	attributes: float32[] = [];
	vertexIndex: int32 = 0;
	instanceIndex: int32 = 0;
	// A fragment's @builtin(position) lane by lane, and how far the last pixel of an area is from it.
	pixelX: float32 = 0.0;
	pixelY: float32 = 0.0;
	pixelDepth: float32 = 0.0;
	pixelShare: float32 = 1.0;
	areaWidth: float32 = 0.0;
	areaHeight: float32 = 0.0;
	frontFacing: boolean = true;
	// The program's uniform blocks one after another, at GPUCpuBlock.first.
	uniforms: float32[] = [];
	position: float32[] = [0.0, 0.0, 0.0, 1.0];
	varyings: float32[] = [];
	// How much each varying changes from a pixel to the next one right and the next one down.
	slopesX: float32[] = [];
	slopesY: float32[] = [];
	// Over a rectangle of pixels, what each varying reaches and the axes it changes along.
	lows: float32[] = [];
	highs: float32[] = [];
	axes: int32[] = [];
	// The way an `area` function takes through its open branches, how many it met, and what decides them.
	way: int32 = 0;
	forks: int32 = 0;
	forkedOn: int32 = 0;
	texel: float32[] = [0.0, 0.0, 0.0, 0.0];
	// The same of a texture of whole numbers.
	words: uint32[] = [0, 0, 0, 0];
	color: float32[] = [0.0, 0.0, 0.0, 0.0];
	sample: (stage: GPUCpuStage, texture: int32, sampler: int32, u: float32, v: float32) => void;
	load: (stage: GPUCpuStage, texture: int32, x: int32, y: int32, layer: int32) => void;
	widthOf: (stage: GPUCpuStage, texture: int32) => int32;
	heightOf: (stage: GPUCpuStage, texture: int32) => int32;

	constructor(
		sample: (
			stage: GPUCpuStage,
			texture: int32,
			sampler: int32,
			u: float32,
			v: float32,
		) => void,
		load: (stage: GPUCpuStage, texture: int32, x: int32, y: int32, layer: int32) => void,
		widthOf: (stage: GPUCpuStage, texture: int32) => int32,
		heightOf: (stage: GPUCpuStage, texture: int32) => int32,
	) {
		this.sample = sample;
		this.load = load;
		this.widthOf = widthOf;
		this.heightOf = heightOf;
	}
}

export struct GPUCpuBlock {
	binding: int32;
	first: int32;
	floats: int32;
}

export struct GPUCpuProgram {
	// Each answers false for a vertex or pixel the stage discards.
	vertex: ((stage: GPUCpuStage) => boolean) | null;
	fragment: ((stage: GPUCpuStage) => boolean) | null;
	// What the fragment's colour depends on over the rectangle in lows and highs, on one way through
	// its open branches: ask by askArea (src/shader/printCpu/range.ms).
	area: ((stage: GPUCpuStage) => int32) | null;
	varyings: int32;
	blocks: Vec<GPUCpuBlock>;
}

// What a CPU build calls GPUShaderModuleDescriptor (../types.ms): the stages as functions, where another backend compiles
// text. A field of the shared struct would put bytes into every build.
export struct GPUCpuModuleDescriptor extends GPUShaderModuleDescriptor {
	cpu: GPUCpuProgram;
}
