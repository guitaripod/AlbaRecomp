#!/usr/bin/env python3
"""Patch an unpacked AlbaRecomp runtime tree for iOS. Once per tree.

    ALBA_ROOT=~/alba-ios python3 patch_runtime.py

ALBA_ROOT must contain src/{runtime,gen,include,vulkan}. The patches:

  xrc_cocoa.c     the macOS window is not compiled on iOS (xrc_ios.m replaces it)
  sdl_static.c    SDL2 is linked in, as on Windows (no dylib to load on iOS)
  xrc_rt.c        the SDL2 table is the library; the cfg lives in Documents (the bundle is read-only)
  host_steam.c    no libproc on iOS: no Steam process check
  vk_d3d9.c       an iOS window branch (ios_block.c), MoltenVK linked in (vkGetInstanceProcAddr as a function)
"""
import os
import sys

root = os.environ.get("ALBA_ROOT")
if not root:
    sys.exit("ALBA_ROOT is not set (a folder with src/runtime, src/gen, src/include, src/vulkan)")
RT = os.path.join(root, "src/runtime")
INC = os.path.join(root, "src/include")
HERE = os.path.dirname(os.path.abspath(__file__))


def sub(path, old, new, count=1):
    p = os.path.join(RT, path)
    s = open(p).read()
    if new in s:
        print(f"{path}: already")
        return
    if s.count(old) < 1:
        sys.exit(f"{path}: not found: {old[:70]!r}")
    open(p, "w").write(s.replace(old, new, count))
    print(f"{path}: patched")


sub("xrc_cocoa.c", "#if defined(__APPLE__) || defined(XRC_COCOA_EMU)",
    "#if (defined(__APPLE__) && !defined(XRC_IOS)) || defined(XRC_COCOA_EMU)")

sub("sdl_static.c", "#ifdef _WIN32\n#include <stdio.h>",
    "#if defined(_WIN32) || defined(XRC_IOS)\n#include <stdio.h>")

sub("xrc_rt.c", "#ifndef _WIN32\n#include <dlfcn.h>",
    "#if !defined(_WIN32) && !defined(XRC_IOS)\n#include <dlfcn.h>")
sub("xrc_rt.c",
    "void *xrc_dlsym(void *lib, const char *name) { return lib == (void *)&sdl_static_lib ? xrc_sdl_static_sym(name) : (void *)GetProcAddress((HMODULE)lib, name); }",
    "#ifdef XRC_IOS\nvoid *xrc_dlsym(void *lib, const char *name) { return lib == (void *)&sdl_static_lib ? xrc_sdl_static_sym(name) : dlsym(lib, name); }\n#else\nvoid *xrc_dlsym(void *lib, const char *name) { return lib == (void *)&sdl_static_lib ? xrc_sdl_static_sym(name) : (void *)GetProcAddress((HMODULE)lib, name); }\n#endif")
sub("xrc_rt.c",
    "#endif\n\tif (!n || n >= sizeof self - 8) return;",
    "#endif\n#ifdef XRC_IOS\n\t{\n\t\tconst char *h = xrc_getenv(\"HOME\");\n\t\tsnprintf(self, sizeof self, \"%s/Documents/AlbaRecomp.cfg\", h && *h ? h : \".\");\n\t\tn = strlen(self);\n\t}\n#endif\n\tif (!n || n >= sizeof self - 8) return;")

sub("host_steam.c",
    "#elif (defined(__linux__) && defined(__x86_64__) && !defined(__ANDROID__)) || defined(__APPLE__)",
    "#elif (defined(__linux__) && defined(__x86_64__) && !defined(__ANDROID__)) || (defined(__APPLE__) && !defined(XRC_IOS))")

ios_block = open(os.path.join(HERE, "ios_block.c")).read()
sub("vk_d3d9.c",
    "#elif defined(__APPLE__) || defined(XRC_COCOA_EMU)\nstatic int mac_fs;",
    "#elif defined(XRC_IOS)\n" + ios_block +
    "#elif (defined(__APPLE__) && !defined(XRC_IOS)) || defined(XRC_COCOA_EMU)\nstatic int mac_fs;")
sub("vk_d3d9.c", "#if defined(__APPLE__) || defined(XRC_COCOA_EMU)\n\tchar t[1024];",
    "#if (defined(__APPLE__) && !defined(XRC_IOS)) || defined(XRC_COCOA_EMU)\n\tchar t[1024];")
sub("vk_d3d9.c",
    '#ifndef _WIN32\n\t{ /* the Vulkan loader: XRC_VK_LIB, else the system\'s; macOS: the Vulkan SDK\'s / Homebrew\'s loader, or MoltenVK',
    '#ifndef _WIN32\n#if defined(XRC_IOS)\n\tvk_lib = (void *)1; /* (MoltenVK linked in) */\n#else\n\t{ /* the Vulkan loader: XRC_VK_LIB, else the system\'s; macOS: the Vulkan SDK\'s / Homebrew\'s loader, or MoltenVK')
sub("vk_d3d9.c",
    '\t\tif (vk_lib && found) xrc_setenv("SDL_VULKAN_LIBRARY", found, 0);\n\t}\n#endif',
    '\t\tif (vk_lib && found) xrc_setenv("SDL_VULKAN_LIBRARY", found, 0);\n\t}\n#endif\n#endif')
sub("vk_d3d9.c",
    '\tvkGetInstanceProcAddr_ = (PFN_vkGetInstanceProcAddr)dlsym(vk_lib, "vkGetInstanceProcAddr");',
    '#if defined(XRC_IOS)\n\t{\n\t\textern PFN_vkVoidFunction vkGetInstanceProcAddr(VkInstance, const char *);\n\t\tvkGetInstanceProcAddr_ = vkGetInstanceProcAddr;\n\t}\n#else\n\tvkGetInstanceProcAddr_ = (PFN_vkGetInstanceProcAddr)dlsym(vk_lib, "vkGetInstanceProcAddr");\n#endif')

h = os.path.join(INC, "xrc.h")
s = open(h).read()
if "cntvct_el0" in s or "3000000000ull" in s:
    print("xrc.h: rdtsc is real already")
else:
    old = "XRC_INLINE u64 xrc_rdtsc(void) {\n#if defined(__x86_64__) || defined(__i386__)\n\treturn __builtin_ia32_rdtsc();\n#else\n\tstatic u64 t;\n\treturn t += 1000;\n#endif\n}"
    new = "XRC_INLINE u64 xrc_rdtsc(void) {\n#if defined(__x86_64__) || defined(__i386__)\n\treturn __builtin_ia32_rdtsc();\n#else\n\tstruct timespec ts;\n\tclock_gettime(CLOCK_MONOTONIC, &ts);\n\treturn (u64)ts.tv_sec * 3000000000ull + (u64)ts.tv_nsec * 3ull;\n#endif\n}"
    if old in s:
        if "#include <time.h>" not in s:
            i = s.index("\n */\n") + len("\n */\n")
            s = s[:i] + "#include <time.h>\n" + s[i:]
        open(h, "w").write(s.replace(old, new, 1))
        print("xrc.h: patched (rdtsc)")
    else:
        sys.exit("xrc.h: rdtsc anchor not found")
print("done")
