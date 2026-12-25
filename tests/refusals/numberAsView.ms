// expect: 4:12 Argument type mismatch in 'destroyView' arg 0: got int32, expected ImageViewId
import { destroyView } from "../../src/gpu/door";

destroyView(3);
