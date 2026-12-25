// expect: 5:13 Argument type mismatch in 'destroyImage' arg 0: got ImageViewId, expected ImageId
import { destroyImage, makeImage, makeTextureView } from "../../src/gpu/door";

const view = makeTextureView(makeImage([0xFFFFFFFF], 1, 1));
destroyImage(view);
