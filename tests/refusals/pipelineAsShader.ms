// expect: 6:14 Argument type mismatch in 'destroyShader' arg 0: got PipelineId, expected ShaderId
import { destroyShader } from "../../src/gpu/door";
import { NO_PIPELINE } from "../../src/gpu/handles";

const pipeline = NO_PIPELINE;
destroyShader(pipeline);
