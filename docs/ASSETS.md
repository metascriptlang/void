# Loading assets

What the code cannot say about `src/loader`, `src/assets/imageLoad.ms`, `src/assets/imageTexture.ms` and `src/void3d/gltfLoad.ms`: what each part follows, what was tried, and what was measured. The calls and their contracts are in the comments of those files.

## How it reads in an app

```ts
loadImage(asset("./card.png"));            // shipped beside the program, checked by the compiler
useHttpFiles("cache/files", { maxBytes: 200 * 1048576 });   // kept for the next run, and offline
resolveUrls((url) => manifest.get(url) ?? url);
requestFilesWith((url) => url.startsWith(API) ? { headers: { authorization: `Bearer ${token}` } } : {});

const board = loadGltfFile("art/board.glb", GltfMaterialImport.Pbr);
const table = new LoadGroup("table");
table.add(board);
for (const art of prefetchImages(cards)) { table.add(art); }
table.add(loadImage(asset("./logo.png")));

const title = loadFont(asset("./cinzel.ttf"));
label.setFont(title.font);                 // the default font until the file arrives
table.add(title);

// each frame
settleLoads();
bar.setProgress(table.progress());         // 0 to 1
if (board.data !== null && !mounted) { mount(board.data); }   // before its images arrive

useMeshopt();                              // once, for files gltfpack or Blender packed
useDraco();                                // once, for files with KHR_draco_mesh_compression
usePhysicalMaterials();                    // once, for glass, clearcoat, sheen and the other KHR_materials_*
useExr();                                  // once, for OpenEXR pictures; a Radiance .hdr needs no call
useBasis();                                // once, for KTX2 files of Basis Universal, or packed with Zstandard

// a sky that lights a scene
const sky = loadImage(asset("./sky.hdr"), { maxWidth: 4096 });
await sky.loaded;
const panorama = panoramaTexture(sky);     // linear light; imageTexture(sky) draws it as a picture
if (panorama.ok) { const light = Environment.fromPanorama(panorama.value.texture); }

// a texture already in the GPU's own blocks: smaller in memory, with its mips in the file
loadImage(textureVariant({ bc: asset("./wall.bc.ktx2"), astc: asset("./wall.astc.ktx2"), other: asset("./wall.webp") }));

loadImage("photos/4000x3000.jpg", { maxWidth: 400 });    // decoded to 400x300, 0.5 MB in place of 48
loadImage("photos/4000x1000.jpg", { maxWidth: 400, maxHeight: 400, fit: "cover" });   // 1600x400, to fill the box

imageCache().limitIdle(64 * 1048576);
imageCache().clearIdle();                  // on a memory warning
imageCache().evict("art/card.png");
table.letGo();                             // frees what nothing draws
await clearHttpFiles();                    // forgets every kept file

// while developing: an edited image, .glb or .bin shows without a restart (`msc run --hcr`, or
// -d:voidLiveAssets); nodes the app built from a document are its own to build again
board.whenReloaded(() => remount(board.data));

// with no frame loop, as in a test or a tool
const config = loadFile("config.json");
await config.loaded;                       // rejects with the entry's error
```

## What each part follows

| Part | Reference |
|---|---|
| One entry per URL, counted by its holders | Bevy `AssetServer::load`, server/mod.rs:315-418 @451aa55b1 |
| The URL's scheme picks the source; HTTP is turned on by name | Bevy `AssetPath`, path.rs:107-136; `WebAssetPlugin`, io/web.rs:14-60 |
| `asset` and its packaging step (`assetBuild.ms`, `shipAssets.ms`) | Dioxus `asset!`, manganis-macro/src/asset.rs @88120a7c3; the names read back from the built program and hashed after the build, cli/src/build/assets.rs |
| `entry.loaded`, settled with no frame; a release first rejects | three.js `loadAsync`, Loader.js:108-116 @61de141; CSS Font Loading `FontFace.loaded`; Bevy `wait_for_asset` and `NotLoaded`, server/mod.rs:1533, 2379 |
| A native local file is read on the pool: 85 MB asked in 1 ms, read in 100-149 ms (was 153 ms on the frame) | Bevy's `FileAssetReader` on its IO pool |
| Natively a document is decoded on the pool, with its meshopt views, Draco meshes and inline images: a .glb of 62,500 vertices holds a frame 1.1 ms (was 32) and is ready as soon (39 ms). A task of the app's own does as `readOnPool` in `gltfLoad.ms`: `gltfInputs` and `importOf` before `spawn`, since they read what the app turned on, `pooled` inside it, `shared` after; `loadGlb` and `loadGltf` read those switches themselves, so `spawn` refuses them | Bevy server/mod.rs:418 @451aa55b1; Godot resource_loader.cpp:845 @e7cfa29 |
| In a browser a document is decoded in a Worker (`gltfWorker.ms`, `src/loader/workers.c`): a program of its own with the codecs the page turned on, built and shipped by the packaging step; up to four, let go after a second idle | Babylon `AutoReleaseWorkerPool`, Misc/workerPool.ts:113-231, and dracoCodec.ts:51-58 @dafb8b0; three.js DRACOLoader.js:405-500 @61de141. Both parse the document on the page. Ledger `parity/webgltf.md` |
| In a browser a picture of Basis Universal, Zstandard, OpenEXR or Radiance is decoded in a Worker of the same kind (`src/assets/pictureWorker.ms`), once the page called `useBasis()` or `useExr()`; a page that calls neither ships none. While a UASTC picture of 4096 by 4096 becomes BC7 the page's longest frame is 16 to 23 ms, and 590 to 602 ms where no Worker starts (tests/integration/pictureOffFrame.ms, m1m, Chrome, WebGL2, 2026-12-23); its program is 393 KB | three.js KTX2Loader.js:512 @61de141 and Babylon khronosTextureContainer2.ts @dafb8b0 for Basis Universal; both decode float pictures on the page |
| `createObjectURL` and `revokeObjectURL`: a real blob: URL in a browser, natively `blob:void/<n>` naming a copy | File API `URL.createObjectURL`; Babylon fileTools.pure.ts:399 takes blob: as any URL; Bevy memory `Dir::insert_asset`, io/memory.rs:65 |
| The default font is a file named by `asset()` and read by the loader, left out with `-d:voidNoDefaultFont`; natively the first text reads it on the spot when it has not arrived, in a browser the first frame of `voidRun` and the start of a host view do | Flutter web initialization.dart:165-170 @6c7c938f; Godot `load_threaded_get`, doc/classes/ResourceLoader.xml:122-131 @e7cfa29; ledger `default-font.md` |
| `loadFont`: one font per URL, its `FontId` usable at once, never unloaded | Expo `loadAsync`, expo-font Font.ts @cb88164; the text shown meanwhile, CSS `font-display: swap` |
| Text is laid out again when a font arrives | Flutter `systemFontsDidChange`, rendering/object.dart:4693, paragraph.dart:881 @f101991 |
| `useHttpFiles(name)`: a directory natively, a Cache of the page in a browser; a kept http(s) URL is used without asking, an evicted one is asked about, and the kept copy answers when no server does | Bevy `web_asset_cache`, io/web.rs:228-270; transformers.js cache.js:59-71, hub.js:240-272 @26ad3dd0b |
| `maxBytes`: the longest unused leave until half is left | SDWebImage SDDiskCache.m:218-240 @c3ad5e1a9, which Expo Image uses |
| A read of a state, a draw or a text measured runs no code of the app: only the host between two frames and `settleLoads` take what arrived. Every waiter is answered | Bevy server/mod.rs:1590-1650, 1896-1925. Godot's own wait flushes its message queue, so it does run code (resource_loader.cpp:970-976) |
| At most six native requests at once, and fewer below eight cores, so that two threads of the pool stay for files and decodes; those a prefetch asked for last | a browser's own limit per server; PlayCanvas http.js:95 @e8346e7. Bevy's requests have threads of their own, io/web.rs:166, and its IO pool two of eight cores, task_pool_plugin.rs:121-127 @451aa55b1 |
| A document whose image failed is Failed and keeps its meshes | Bevy server/mod.rs:1597-1655 |
| KTX2 blocks (`src/assets/ktx2.ms`) with the mips of their file; a format the device lacks is refused by name | Bevy bevy_image/src/ktx2.rs:32-262; three.js KTX2Loader.js:492-507 @61de141 |
| `keepTexturesWithin(bytes)` (`src/assets/textureBudget.ms`), called once a frame: while the KTX2 textures of 3D materials hold more, those out of sight for sixty frames give up the levels longer than 64 texels, longest unseen first; one seen again has them back when its file is read. Nothing in sight is made coarser | Heaps hxd/res/TextureStream.hx @61ac399b. It copies the levels a texture keeps, one level a step, which GL has no call for with blocks: here the small levels stay in memory and a texture goes down to them at once |
| `textureVariant`: one file per family of GPU, BC asked first | Godot core/io/resource_importer.cpp:93-107 @e7cfa29; PlayCanvas asset.js:463-475 @e8346e7 |
| A glTF texture whose only image is KTX2, in the core source or in KHR_texture_basisu; after `useBasis()` a KTX2 image comes before the texture's others | Bevy bevy_gltf/src/loader/mod.rs:1310-1322; three.js GLTFLoader.js:1503-1547 @61de141 |
| `usePhysicalMaterials()`: the KHR_materials_* extensions, with a transform, a uv set and a sampler per map; a program that does not call it links none of it, and a material that needs none is drawn by the stock programs either way | three.js MeshPhysicalMaterial @61de141 (`src/void3d/physicalShader.ms`; [VOID3D.md](VOID3D.md) "glTF physical materials") |
| KHR_lights_punctual, KHR_node_visibility, KHR_materials_variants, EXT_mesh_gpu_instancing, POINTS and LINES, mirrored nodes | three.js GLTFLoader.js:731-790, 3380-3440 @61de141; PlayCanvas mesh-instance.js `flipFacesFactor` @e8346e7; ledger `parity/samples.md` |
| Levels of detail, drawn one at a time: MSFT_lod with MSFT_screencoverage, siblings named `<name>LOD0` to `LOD9`, and an FBX LodGroup. Without thresholds the first three lower levels begin at 0.5, 0.2 and 0.01 of the screen's shorter side, a level past them is never drawn, and the last is never hidden. A level by name is drawn at the finest one's place while what stands under that one stays; one of MSFT_lod or of a LodGroup is a whole node where the file places it. A level may have materials of its own. A model draws its finest level alone when a level bends, holds levels, is sheared against the finest or moves by itself in a clip (`src/void3d/gltfLevels.ms`, `gltfLevelNode.ms`) | Heaps HMDOut.hx:713-739, Library.hx:282-306 and ModelDatabase.hx:31-34 @61ac399b; UnityGLTF ImporterLODs.cs @fc11f23 for a coverage list too short; ufbx.h `ufbx_lod_group` |
| `generateLevels(data, steps)`: levels for the models of a document that names none, each step the share of the triangles to keep and how far the surface may move; called before `addGltfAssets`. `MeshData.simplified` does it for an app's own mesh (`src/void3d/generatedLevels.ms`, `meshSimplify.ms`) | meshoptimizer `meshopt_simplify` @67a14bf, LockBorder and Prune (`src/void3d/meshopt/simplify.ms`); normals, colours and uvs carry no weight in what is removed, as in Heaps' call of it; Heaps HMDOut.hx:1318-1346 @61ac399b |
| An extension a file uses without requiring it never refuses the file; `GltfMaterial.undrawn` names it when it changes the look | glTF 2.0 §3.12 |
| KHR_mesh_quantization, and rotation keys rounded by their encoder | Bevy, three.js; Khronos' own samples |
| `useMeshopt()`: EXT_ and KHR_meshopt_compression, unpacked view by view, with nothing linked in a program that does not call it | meshoptimizer @67a14bf4 (`src/void3d/meshopt.ms`); three.js `setMeshoptDecoder`, GLTFLoader.js:1669-1684; the checks, Bevy khr_meshopt_compression.rs:98-212 |
| `useDraco()`: KHR_draco_mesh_compression, unpacked primitive by primitive, with nothing linked in a program that does not call it | google/draco @d6c1acf (`src/void3d/draco.ms`), with the features of its glTF build; three.js `setDRACOLoader`, GLTFLoader.js:1941-2005; 1081 streams, 253 of them Khronos', give the bytes Google's decoder gives |
| A file edited while the program runs is loaded again beside its entry, which then takes the contents; one that fails leaves what was drawn | Godot `Resource::reload_from_file`, core/io/resource.cpp:234-276; Heaps hxd/res/Image.hx:524-541, LocalFileSystem.hx:143-199 @61ac399b |
| `resolveUrls` | three.js `LoadingManager.setURLModifier` @61de141 |
| `requestFilesWith`: headers, cookies and the time a server may stay silent, by URL | three.js Loader.js:154, 194 @61de141; Babylon webRequest.ts:29; Godot http_request.cpp:128. The 30 s it takes by default are std's own for a native request |
| `useBasis()`: a KTX2 file of Basis Universal, ETC1S or UASTC LDR, becomes BC7, ASTC 4x4, ETC2 or RGBA8, whichever the device samples, with the mips of its file; levels packed with Zstandard are read. Nothing of it is linked in a program that does not call it | basis_universal as Godot @e7cfa29 has it (`src/assets/basis*.ms`), held to what three.js' and Babylon's builds of it give; the choice of blocks, three.js KTX2Loader.js:745-900 @61de141; Zig's Zstandard decoder @16d31ceed5 (`src/assets/zstd.ms`). Ledger `parity/basis.md` |
| Radiance `.hdr` (`src/assets/hdr.ms`) and, after `useExr()`, OpenEXR `.exr` (`src/assets/exr.ms`): half floats on every target, since WebGL2 filters no 32-bit ones. A program that does not call `useExr` links no EXR decoder | Babylon hdr.ts @dafb8b0 and Radiance's color.c @3b06e450; three.js EXRLoader.js @61de141 and OpenEXRCore v3.4.6; Bevy keeps both behind features. Ledger `parity/hdr.md` |
| Float colour drawn as a picture is encoded as 8-bit colour is and goes on past white; `panoramaTexture` and data texels keep the file's own values | three.js `LinearSRGBColorSpace` on both loaders; void3d's own `srgbToLinear` |
| A picture longer than the device's textures is drawn from a smaller copy and says so; its `width` and `height` stay the file's | three.js `resizeImage`, WebGLTextures.js:49-91; Babylon thinEngine.pure.ts:3366-3368 |
| A JPEG or PNG stands as its Exif orientation says, natively too | Chrome's `createImageBitmap`, all eight compared; a WebP's is ignored, as there |
| `maxWidth` and `maxHeight` of `loadImage`: the picture keeps its shape and is never enlarged, inside the box they make or, with `fit: "cover"`, just large enough to fill it (Coil `Scale.FILL`, DecodeUtils.kt:64-67 @e297601), each size is an entry of its own, and an entry of the whole image serves every size. A KTX2 file is drawn as it is | Coil's `Precision.INEXACT`, MemoryCacheService.kt:126 @e297601; Expo `ImageLoadOptions`, Image.types.ts:930-939 @cb88164; Flutter `ResizeImageKey`, image_provider.dart:801 @f101991 |
| `data:` URLs, broken base64 refused | WHATWG fetch "data: URL processor"; eleven spellings compared with Chrome |
| A draw is skipped until its own image is there | Bevy `RetryNextUpdate`, render_asset.rs:22; Babylon mesh.pure.ts:4023 @dafb8b0 |
| A 2D texture is clear until its image arrives | three.js default texture, renderers/common/Textures.js:475-480 |
| Progress of a document: half the file, half its images | Godot `_dependency_get_progress`, core/io/resource_loader.cpp @e7cfa29 |
| A group is done when no member waits, failures listed | Babylon assetsManager.ts:1330-1460 |
| A request without an answer is sent three more times | Babylon retryStrategy.ts:6-22 |
| `limitIdle`, `clearIdle`, `evict`, `peek`; at most 1000 unheld entries | Flutter image_cache.dart:138-262, 498 @f101991; Godot `get_cached_ref` |
| A failed URL is tried again by the next load | Babylon baseTexture.pure.ts:662-666; Bevy server/info.rs:275-290 |
| One GPU image per entry, drawn by every 2D and 3D texture of it, which stays while the entry is idle; one more for void3d's mips. Its pixels leave the program's memory once uploaded, and a lost device loads the file again | Heaps Image.toTexture and `tex.realloc`, hxd/res/Image.hx:612-658 @61ac399b; Bevy, one `GpuImage` per asset, render_asset.rs:5-50 @451aa55b1 |

Where they disagree: Godot and Babylon free a decoded image with its last holder; Void keeps unheld ones up to 100 MiB, as Flutter does, because a list that scrolls back would decode them again.

## Tried and rejected

- Files as bytes in the program (`embeddedFile`, a C `#embed` as Bevy's `embedded_asset!`; removed 2026-12-22 by the person's decision). It bought no speed. On m1m (macOS), `--release`, median of 9 fresh processes, ms from the call to the bytes:

  | Bytes | In the program, first read | A file, first read | In the program, cached | A file, cached |
  |---|---|---|---|---|
  | 411 KB | 1.29 | 0.94 | 0.50 | 0.64 |
  | 10 MB | 31.8 | 13.0 | 12.4 | 12.1 |
  | 40 MB | 129 | 50.4 | 50.0 | 48.2 |

  The file is read on the pool, so the caller gets its frame back after 0.1 ms; bytes in the program were copied on the caller's thread for the whole time. Not measured on the web, where they also made the wasm larger to download.
- std's `fetch` on the frame's thread for native HTTP: looking up the name and connecting still block. `http.ms` runs `fetchSync` on the pool.
- HTTP in the loader itself: a program that only reads files is 184 KB in release, and 1.1 MB once it calls `useHttpFiles`, most of it TLS.
- A 2D sprite that repaints by itself without `textureRevision`: a retained `Scene2D` stayed clean after the image arrived and kept a view that was gone.

- The promise of `loaded` as a field of the entry: an image texture's realloc closure then captures the entry, and an Owned closure refuses a capture that can close a cycle. The promises live in a map beside the entries, as the listeners of `whenSettled` do.
- A name for a shipped file without the code naming it: a folder listed in build.ms ships unused files and none of a library's, and needs a map fetched before the first load. `import card from "./card.png"`, `new URL(…, import.meta.url)` and `require` need the compiler to change. Ledger: `.wt/traces/void-asset-load/shipped-file-name.md`.

## Ceilings

- A page sees an edited `asset()` file only while the packaging step stays: build with `VOID_WEB_MSCFLAGS=-d:voidLiveAssets sh scripts/build-web.sh`, then run `built=out/release/gl/<program>; $built/shipAssets $built/inputs.d $built/<program>.js web/gl --watch`. It asks the server for each file's version four times a second.
- Fonts and native http(s) files do not reload, a picture inside a .glb shows once the app builds the document again, and tiles cut from an image that changed size stay as they were.
- In a browser a document or a picture is decoded on the frame, and the console says so once for each, when no Worker starts (its policy needs `worker-src 'self'`, with `blob:` when the assets come from another server) or when the page was not packaged. A page built without `build-web.sh` or `shippedProgram` runs `shipAssets <depfile> <program>.js <out> --msc=<path>` on its build. A `--target=js` page always decodes on the frame, since `asset` cannot package one.
- The file a Worker decodes is copied for it on the frame, because the images inside are read from the page's own copy, and what it answers is copied into the program's memory there.
- A file reports no progress until it has arrived when its server names no length, or in a page when it is compressed and `x-file-size` does not say its size.
- `useHttpFiles` keeps an http(s) URL until it is evicted; use names that change with the content. A file beside the page is asked for each visit and kept only for when its server does not answer.
- A page opens offline only by the browser's own cache or a service worker of the app's; Void writes none (Flutter dropped its own in 3.41). A store in a page needs https or localhost, and Safari drops one after seven days without a visit.
- A native request follows redirects with its headers, and drops `Authorization`, `Proxy-Authorization` and `Cookie` when one leads to another origin, as a browser does; a header of the app's own naming goes along. A native program has no cookies, so `credentials` changes nothing there.
- A file kept by `useHttpFiles` is found by its URL alone, whichever user's token fetched it: call `clearHttpFiles` when the user changes.
- A native picture longer than 16384 pixels a side is refused by name; a browser decodes any size. A float picture is held to 16384 a side and 1 GB on every target.
- A browser decodes a Radiance picture on the frame, once its file is there, unless the page called `useBasis()` or `useExr()`: use `maxWidth`, or a smaller file.
- A Radiance file is read with its rows from the top only, and its EXPOSURE is not applied. An OpenEXR's chromaticities are not looked at: its colour is taken as Rec. 709. Refused by name: deep pictures, HTJ2K and Zstandard, whole-number colour, and files whose only colour is in named layers.
- `maxWidth` shrinks a panorama to any width; an environment needs one exactly twice as wide as high, so ask for an even one. An environment's own `hdrMax` caps its light at 10.
- WebGL2 draws the mips of a float picture only with EXT_color_buffer_float; without it the texture is refused by name, and one without mips draws.
- `keepTexturesWithin` counts only KTX2 textures longer than 64 texels that a 3D material draws; a PNG or a WebP with the mips void3d draws keeps them all, and so does what void2d or `asView` draws. It reads no free memory from the driver (Heaps `MIN_GPU_FREE`), loads the whole file rather than the missing levels, and has no `REDUCE_VISIBLE`, so what is in sight may go past the budget.
- After a lost device a native image is clear until its file has loaded again. One whose source is gone by then (a revoked `blob:` URL, a server that no longer answers) is Failed, named, and stays clear. A browser keeps its bitmap and draws at once, except for KTX2.
- An image drawn both with void3d's mips and without them is decoded twice natively, and the second one appears once it has loaded.
- glTF asks a client to ignore Exif in its JPEGs; Void turns them, as three.js does through the browser.
- A native answer that names no length (`Content-Length` or chunked) is loaded and not kept: over plain http std reports a cut one as whole.
- `asset` takes a path written out; a name made at run time is a URL or goes through `resolveUrls`. A native program keeps each name's key, because writing into it would break its signature; only a web program gets content hashes.
- `shippedProgram` packages a `--target=js` program as it does a wasm one (`scripts/asset.test.mjs`, run by node); no page that draws text or a picture has been packaged this way yet. A file named only by a function the entry module exports is shipped, because the bundle keeps that function.
- In an app bundle the files go where Ion's `Target.assets` puts them: `assets: [{ source: "out/<target>/assets", destination: "assets" }]` lands in `Contents/Resources/assets` on macOS, which `shippedPath` reads, the bundle root on iOS and the APK's assets on Android. Ion's generated build runs `msc build <entry>`, not the app's build.ms, so the app runs the packaging step before Gradle or Xcode, or the build stops on a missing folder (Ion's reply, `.inbox/void/2026-12-21-ion-reply-asset-files-in-app-bundles.md`).
- On Android a shipped file is read through `readShippedFilesWith(readResource)`, on the pool, so the app needs an Ion whose `readResource` answers each thread for itself (f29916d); with an older one two reads at once may answer each other's. Run on an Android phone with one 80 KB file while it was still read on the frame; not run on a device since, nor with images or models.
- A `--target=js` program starts drawing before the default font arrives and lays its text out again once it has (not run on a page).
- `loadFont` names no family: once loaded, `registerFace(entry.url, family, weight, style)` puts it in one.
- A desktop program nobody packaged reads each `asset()` from the source tree, as `cargo run` does under Dioxus (core-types/src/bundled.rs @88120a7c3), so it runs on the machine that built it only. A page or a phone has no source tree: without the packaging step its files are missing, and the program names each one.
- A Draco primitive whose accessors count other triangles or vertices than its stream holds is refused, where three.js takes the stream's.
- Blocks are drawn as their file holds them: one longer than the device's textures is refused, not made smaller, and sides are multiples of 4; a Basis Universal picture of other sides comes as RGBA8. A normal map in BC5 or EAC RG11 has no blue channel, and the lit programs work it out from the other two. A glTF draws a KTX2 image from a file of its own or from inside the .glb, not from base64 or a buffer file.
- Of the 224 `.gltf` documents of the Khronos samples (@6927e3f, with their Draco, meshopt, quantized and KTX2 twins, their pictures not decoded) 223 open after `usePhysicalMaterials()`, `useBasis()`, `useDraco()` and `useMeshopt()`. SpecGlossVsMetalRough does not: it requires the archived KHR_materials_pbrSpecularGlossiness. A release build on a busy Linux host opened 1.05 million vertices in 0.36 s and 409 thousand with 575 thousand triangles in 1.1 s, off the frame. An app's own textures need no transcoder (ledger `compressed-textures.md`).
- Opened and not shown: KHR_materials_scatter and KHR_materials_diffuse_roughness, JOINTS_1, TEXCOORD_2 and up, variants of a skinned or morphed primitive, and the instances of a skinned or morphed mesh, which is drawn once.
- A model whose levels of detail bend (a skin or morph targets), or hold levels of their own, draws its finest level alone; an FBX group that changes by distance changes at the default shares of the screen, and `leftOut` says so.
- `generateLevels` leaves whole a model that is skinned, morphs, has material variants or is made of lines, and one of single quads, such as leaves, since the border of an open mesh stays. It runs on the thread that calls it: 65,536 triangles to a quarter took 35 ms on an M3 Max.
- A physical material reads seven maps, or six when it transmits: the extension whose maps find no place is left out whole and named in `undrawn`, or refused by name when the file requires it. No Khronos sample needs more than six.
- Basis Universal, after `useBasis()`: where no Worker starts, a browser transcodes a picture on the frame, as it decodes a document. One read before there is a device comes as RGBA8, as UASTC does where the device has ETC2 alone. BC7 made of ETC1S is not smoothed between blocks, which Godot's newer copy of the transcoder does and those three.js and Babylon ship do not. A two-channel normal map keeps its RRRG layout. Refused by name: UASTC HDR, arrays, cubes, volumes and video. A Zstandard checksum is passed over.
