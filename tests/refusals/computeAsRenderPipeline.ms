// expect: 5:14 Argument type mismatch in 'applyPipeline' arg 0: got ComputePipelineId, expected PipelineId
import { computePipelineFor } from "../../src/gpu/doorCompute.ms";
import { applyPipeline } from "../../src/gpu/draw";

applyPipeline(computePipelineFor(0));
