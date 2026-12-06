# Paddra — AlbaRecomp on iOS

The iOS platform layer for AlbaRecomp: a UIWindow with a `CAMetalLayer` view (MoltenVK's
`VK_EXT_metal_surface`), touches as the mouse, and the game's own `main()` on a thread of its own, as Android's
`xrc_android.c` does.

**State (2026-12-06): builds and runs, stalls on the Square Enix logo.** Full diagnosis in
https://github.com/ps4star/AlbaRecomp/issues/13 — the engine's bootstrap hand-off between its loader (guest thread
1010, waiting on semaphore `1180`) and its job thread (1008, waiting on `11a4`) stops at ~0.63 s on Darwin; on x86-64
Linux the same build runs into the opening movie.

## What is here

    ios/xrc_ios.h, ios/xrc_ios.m   the platform layer (UIWindow, CAMetalLayer, touch, app lifecycle)
    ios/ios_block.c                the vk_d3d9.c platform block (VK_EXT_metal_surface, events, sizes)
    ios/patch_runtime.py           the runtime patches (platform + cfg path + SDL static + Vulkan loader)
    ios/build_ios.sh               compile the pages and runtime for arm64-apple-ios and bundle Paddra.app
    ios/Info.plist, ios/AlbaRecomp.cfg   the app's plist and default settings

## Building

The launcher's build unpacks the runtime and the translated pages into a data folder; work from a copy of that
`src/` tree:

    export ALBA_ROOT=~/alba-ios          # a folder with src/{runtime,gen,include,vulkan}
    cd ios
    python3 patch_runtime.py             # once, patches $ALBA_ROOT/src/runtime in place
    cp xrc_ios.h xrc_ios.m $ALBA_ROOT/src/runtime/
    SDK=$(xcrun --sdk iphoneos --show-sdk-path)
    ./build_ios.sh                       # pages are cached; delete $ALBA_ROOT/build/obj/page_*.o to rebuild them

It needs SDL2 built for arm64 iOS (`deps/sdl-ios/libSDL2.a`) and MoltenVK's ios-arm64 static library, both linked
into the app. Signing is the usual development-profile + `codesign`/`devicectl` flow; the game's 28 GB go in the app's
`Documents` folder (the app reads `alba_data/` there).

The launcher carries the runtime and the pages in its bundle (`FFBUNDL2`, LZMA blocks, paths like `runtime/...`), so
`extract_bundle.py` (below, run against a launcher binary) is how a build tree is obtained without running the
launcher.

## Known state

- MoltenVK on the A20 Pro GPU, swap chain 2316x1512, 40-55 fps presented, CoreAudio 48 kHz, controllers, touch.
- The game loads, renders its first frames, then waits forever in the bootstrap hand-off above; `BinkOpen` is never
  called.
- v10 fixed the ARM64 `xrc_rdtsc` (a fake per-call counter livelocked the frame loop on Darwin); v14 is otherwise the
  same runtime for this path.

Anything that makes the loader/job hand-off work on Darwin gets the game in; the platform layer is not the blocker.
