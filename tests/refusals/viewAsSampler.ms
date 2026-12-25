// expect: 5:25 Argument type mismatch in 'samplerAlive' arg 0: got ImageViewId, expected SamplerId
import { makeImage, makeTextureView, samplerAlive } from "../../src/gpu/door";

const view = makeTextureView(makeImage([0xFFFFFFFF], 1, 1));
console.log(samplerAlive(view));
