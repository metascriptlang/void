import { GPU_MAX_COLOR_ATTACHMENTS } from "./constants.ms";
import { GPUShaderModuleDescriptor } from "./descriptors.ms";

// What a stage asks of the device that runs it. A texture's texel is left in GPUCpuStage.texel.
export interface GPUCpuReads {
	// A 2D texture at the level the quad's slopes ask for.
	sample: (stage: GPUCpuStage, texture: int32, sampler: int32, u: float32, v: float32) => void;
	// Any texture at GPUCpuStage.place: at that level moved by a bias, or at a level given.
	sampleBias: (stage: GPUCpuStage, texture: int32, sampler: int32, bias: float32) => void;
	sampleLevel: (stage: GPUCpuStage, texture: int32, sampler: int32, level: float32) => void;
	// How much of the depths around GPUCpuStage.place, 0 to 1, passes the sampler's comparison.
	compare: (stage: GPUCpuStage, texture: int32, sampler: int32, depth: float32) => float32;
	load: (
		stage: GPUCpuStage,
		texture: int32,
		x: int32,
		y: int32,
		layer: int32,
		level: int32,
	) => void;
	widthOf: (stage: GPUCpuStage, texture: int32, level: int32) => int32;
	heightOf: (stage: GPUCpuStage, texture: int32, level: int32) => int32;
	layersOf: (stage: GPUCpuStage, texture: int32) => int32;
	levelsOf: (stage: GPUCpuStage, texture: int32) => int32;
	// A storage buffer by four bytes.
	wordsOf: (stage: GPUCpuStage, buffer: int32) => int32;
	wordAt: (stage: GPUCpuStage, buffer: int32, at: int32) => uint32;
	floatAt: (stage: GPUCpuStage, buffer: int32, at: int32) => float32;
	// How much a value changes to the quad's next pixel right, and to the next one down.
	slopeX: (stage: GPUCpuStage, value: float32) => float32;
	slopeY: (stage: GPUCpuStage, value: float32) => float32;
}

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
	// The depth a fragment that gives one gave.
	depth: float32 = 0.0;
	// Four floats a colour target.
	color: float32[] = [];
	// A place in a texture, or a direction from a cube's middle, then the layer.
	place: float32[] = [0.0, 0.0, 0.0, 0.0];
	// A fragment run for its neighbours' slopes alone, which goes on after a discard.
	helps: boolean = false;
	device: GPUCpuReads;

	constructor(device: GPUCpuReads) {
		this.device = device;
		for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS * 4; i++) {
			this.color.push(0.0);
		}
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
	// Whether the fragment asks how a value it computes changes from pixel to pixel.
	derives: boolean;
	// Whether the fragment gives its pixel's depth.
	setsDepth: boolean;
	// For a row of a GPUCpuTable: 1 for each of the table's features it has, where they lie in the
	// uniforms, and the input each of its attributes fills, by location.
	features: Vec<float32>;
	firstFeature: int32;
	inputs: Vec<int32>;
}

// The rows of a program table that differ in features alone, which one program draws
// (src/shader/openFeatures.ms).
export struct GPUCpuTable {
	program: GPUCpuProgram;
	features: string[];
	// The feature that declares each input a buffer fills, by place in `features`, -1 for all rows.
	gates: Vec<int32>;
}

// What a CPU build calls GPUShaderModuleDescriptor (../types.ms): the stages as functions, where another backend compiles
// text. A field of the shared struct would put bytes into every build.
export struct GPUCpuModuleDescriptor extends GPUShaderModuleDescriptor {
	cpu: GPUCpuProgram;
}
