// An app that logs each URL that opens it; scripts/iosOpenUrl.sh runs it.

import { init2d, frame2d } from "../../src/examples/renderer2d";

@compile("../../src/examples/iosAppEntry.m");
@include("./iosOpenUrl.h");
@compile("./iosOpenUrl.m", "-fobjc-arc");
extern function openUrlWatch(): void;

@include("../../src/host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

openUrlWatch();
voidRun(800, 600, init2d, frame2d);
