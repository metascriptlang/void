// expect: 6:14 Argument type mismatch in 'applyPipeline' arg 0: got ImageViewId, expected PipelineId
import { makeImage, makeTextureView } from "../../src/gpu/door";
import { applyPipeline } from "../../src/gpu/draw";

const view = makeTextureView(makeImage([0xFFFFFFFF], 1, 1));
applyPipeline(view);
