import { BuildConfig, installDirectory, path } from "std/build";
import { shippedProgram } from "../../../src/loader/assetBuild";

export const native = installDirectory({
	source: shippedProgram({ entry: path("src/main.ms"), args: ["--release"], output: "app" }),
	installSubdir: "native",
});
export const text = installDirectory({
	source: shippedProgram({ entry: path("src/text.ms"), args: ["--release"], output: "text" }),
	installSubdir: "text",
});
export const web = installDirectory({
	source: shippedProgram({ entry: path("src/main.ms"), args: ["--release", "--os=emcc"], output: "app.js" }),
	installSubdir: "web",
});
export const js = installDirectory({
	source: shippedProgram({ entry: path("src/main.ms"), args: ["--release", "--target=js"], output: "app.js" }),
	installSubdir: "js",
});
export const page = installDirectory({
	source: shippedProgram({ entry: path("src/page.ms"), args: ["--release", "--os=emcc"], output: "page.js" }),
	installSubdir: "page",
});

const config: BuildConfig = { entry: "./src/main.ms" };
export default config;
