// expect: 6:14 Argument type mismatch in 'destroyBuffer' arg 0: got ImageViewId, expected BufferId
import { makeImage, makeTextureView } from "../../src/gpu/door";
import { destroyBuffer } from "../../src/gpu/draw";

const view = makeTextureView(makeImage([0xFFFFFFFF], 1, 1));
destroyBuffer(view);
