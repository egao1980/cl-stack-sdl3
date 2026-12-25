# cl-stack-sdl3

[SDL3](https://github.com/libsdl-org/SDL) (windows, input, text input with an
input method, clipboard, cursors, OpenGL ES / Vulkan / Metal surfaces), with
the shared library built from source and shipped as
[cl-repository](https://github.com/egao1980/cl-repository) platform overlays.
The library is loaded at ASDF load.

**Status: natives only.** The repository holds the build script for
`windows-amd64` and the headers of that build. The CFFI binding is not
written yet and nothing is published.

The Lisp code is MIT. The bundled SDL library is zlib-licensed, with HIDAPI
and yuv2rgb (both BSD 3-clause) compiled in: see [NOTICE](NOTICE) and
[LICENSES/](LICENSES).

| | |
|--|--|
| ASDF | `cl-stack-sdl3` |
| GHCR | `ghcr.io/egao1980/cl-systems/cl-stack-sdl3:<sdl-ver>.<rev>` (not published yet) |
| Tracks | [egao1980/cl-stack#1201](https://github.com/egao1980/cl-stack/issues/1201) (slice UI1) |
| Upstream | [libsdl-org/SDL](https://github.com/libsdl-org/SDL) **3.4.22**, built from source |
| Contract | [ui.md, "Self-drawn backend on Impeller (UI)"](https://github.com/egao1980/cl-stack/blob/main/docs/capabilities/ui.md#self-drawn-backend-on-impeller-ui) |

## Platforms

| OS | Arch | State |
|----|------|-------|
| windows | amd64 | `scripts/build-sdl3.ps1` (MSVC, static C runtime) |
| linux, darwin | | later (slice UI6) |

## What is fetched and built

| | SDL |
|--|--|
| Repository | https://github.com/libsdl-org/SDL |
| Release | `release-3.4.22` |
| Archive | `releases/download/release-3.4.22/SDL3-3.4.22.tar.gz` |
| Size | 15668511 bytes |
| SHA-256 | `60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427` |
| Licence | zlib |

The build script checks the archive against the size and the hash before
unpacking it and stops on a mismatch. No prebuilt binary is taken, nothing
else is downloaded, and nothing is installed outside the checkout.

Build options: one shared library, Release, SDL's defaults for the
subsystems (OpenGL, OpenGL ES, Vulkan, HIDAPI on), no static library, no test
library, no tests, no examples. On Windows the C runtime is static, so
`SDL3.dll` imports system DLLs only (`KERNEL32 USER32 GDI32 WINMM IMM32 ole32
OLEAUT32 VERSION ADVAPI32 SETUPAPI SHELL32`).

Built on 2026-12-25 with MSVC 19.52 (Visual Studio 2026 Build Tools), CMake
and Ninja: `SDL3.dll`, 3012096 bytes, in about 30 seconds.

`vendor/sdl3/include/SDL3/` holds the 75 public headers that build installed
(see `vendor/sdl3/ORIGIN`): the binding will be generated from them.

## Consumer

```lisp
(asdf:load-system "cl-stack-sdl3")   ; finds and opens the SDL3 library
```

The library is looked for in `$CL_STACK_SDL3_NATIVE`, then `native/` (the
installed overlay), then `lib/<os>-<arch>/` (a checkout). It is not optional
and there is no fall-back to a system SDL.

## Build the native library locally

```powershell
.\scripts\build-sdl3.ps1                   # → lib\windows-amd64\SDL3.dll
```
