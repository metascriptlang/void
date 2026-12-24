import { benchInit, benchFrame, BenchKind } from "../../src/examples/bench2d";
import { voidRunConfigured } from "../harness/window";

function init(): void { benchInit(BenchKind.EditorChrome); }

voidRunConfigured(1280, 720, 1, 0, init, benchFrame);
