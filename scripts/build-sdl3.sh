#!/usr/bin/env bash
# Build the SDL3 shared library from source into lib/<os>-<arch>/: Linux
# (X11 and Wayland) and macOS arm64. Windows: build-sdl3.ps1.
# Usage: ./scripts/build-sdl3.sh
# Env: DEST_DIR (optional; default lib/<os>-<arch>)
# Needs: git, curl, tar, cmake, a C compiler. Linux: pkg-config and the
# development files of X11, Wayland, EGL and D-Bus that the publish workflow
# installs. macOS: the Xcode command line tools.
#
# The twin of build-sdl3.ps1: the same source archive, checked against the same
# size and SHA-256 before it is unpacked, the same patches. Nothing else is
# downloaded and nothing is installed outside the build directory. Change the
# pins in both files together.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDL_VERSION="3.4.22"
SDL_BYTES=15668511
SDL_SHA256="60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427"
SDL_URL="https://github.com/libsdl-org/SDL/releases/download/release-$SDL_VERSION/SDL3-$SDL_VERSION.tar.gz"
JOBS="$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"

case "$(uname -s)" in
  Linux) os=linux built=libSDL3.so.0 staged=libSDL3.so ;;
  Darwin) os=darwin built=libSDL3.0.dylib staged=libSDL3.dylib ;;
  *) echo "unsupported OS: $(uname -s) (Windows: build-sdl3.ps1)" >&2; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64|amd64) arch=amd64 ;;
  aarch64|arm64) arch=arm64 ;;
  *) echo "unsupported arch: $(uname -m)" >&2; exit 1 ;;
esac
if [[ "$os-$arch" == darwin-amd64 ]]; then
  echo "there is no darwin-amd64 overlay (darwin-arm64 only)" >&2
  exit 1
fi

out="${DEST_DIR:-$ROOT/lib/$os-$arch}"
work="$ROOT/build/sdl3-$SDL_VERSION-$os-$arch"
tgz="$ROOT/build/SDL3-$SDL_VERSION.tar.gz"
mkdir -p "$ROOT/build"

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
if [[ ! -f "$tgz" ]]; then
  echo "==> download $SDL_URL"
  curl -fsSL --retry 3 -o "$tgz.part" "$SDL_URL"
  mv "$tgz.part" "$tgz"
fi
size="$(wc -c < "$tgz" | tr -d '[:space:]')"
got="$(sha256 "$tgz")"
if [[ "$size" != "$SDL_BYTES" || "$got" != "$SDL_SHA256" ]]; then
  rm -f "$tgz"
  echo "size or SHA-256 mismatch for $SDL_URL" >&2
  echo "  expected $SDL_BYTES bytes $SDL_SHA256" >&2
  echo "  got      $size bytes $got" >&2
  echo "The file was deleted; nothing was unpacked." >&2
  exit 1
fi
echo "==> sha256 ok: $(basename "$tgz") ($size bytes)"

rm -rf "$work"
mkdir -p "$work/src"
tar -xzf "$tgz" -C "$work/src" --strip-components=1

# patches/*.patch: upstream commits that no release has yet. The ceiling keeps
# git from taking the source tree for a part of this checkout: it would then
# skip every file and still report success.
for patch in "$ROOT"/patches/*.patch; do
  [[ -e "$patch" ]] || continue
  echo "==> patch $(basename "$patch")"
  GIT_CEILING_DIRECTORIES="$work" git -C "$work/src" apply --verbose "$patch"
done
if ! grep -q 'CloseHandle(s_HotplugEvent)' "$work/src/src/core/windows/SDL_hid.c"; then
  echo "the source has no CloseHandle(s_HotplugEvent): the patch did not reach it" >&2
  exit 1
fi

# One shared library, Release; no static library, no test library, no tests, no
# examples. On Linux every desktop library is opened at run time (SDL's
# default, SDL_DEPS_SHARED), so the overlay needs none of them to load.
flags=(-DCMAKE_BUILD_TYPE=Release "-DCMAKE_INSTALL_PREFIX=$work/prefix" -DCMAKE_INSTALL_LIBDIR=lib
  -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF
  -DSDL_EXAMPLES=OFF -DSDL_INSTALL_DOCS=OFF)
if [[ "$os" == darwin ]]; then
  # The owner's Mac and hosted runners must build the same overlay. 12.0 is
  # also the least macOS of the Impeller library this one is used with.
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-12.0}"
  flags+=(-DCMAKE_OSX_ARCHITECTURES=arm64 "-DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET")
else
  flags+=(-DSDL_DEPS_SHARED=ON -DSDL_X11=ON -DSDL_WAYLAND=ON -DSDL_OPENGLES=ON)
fi
if command -v ninja >/dev/null; then flags+=(-G Ninja); fi

echo "==> cmake/build SDL $SDL_VERSION -> $out"
cmake -S "$work/src" -B "$work/build" "${flags[@]}"
config="$(find "$work/build" -name SDL_build_config.h -print -quit)"
[[ -n "$config" ]] || { echo "SDL_build_config.h not found" >&2; exit 1; }
if [[ "$os" == linux ]]; then
  # A missing development package leaves a driver out without an error.
  for macro in SDL_VIDEO_DRIVER_X11 SDL_VIDEO_DRIVER_X11_XINPUT2 SDL_VIDEO_DRIVER_X11_XCURSOR \
      SDL_VIDEO_DRIVER_X11_XRANDR SDL_VIDEO_DRIVER_WAYLAND SDL_VIDEO_OPENGL_EGL SDL_VIDEO_OPENGL_ES2 \
      SDL_VIDEO_DRIVER_X11_DYNAMIC SDL_VIDEO_DRIVER_WAYLAND_DYNAMIC HAVE_DBUS_DBUS_H SDL_USE_IME; do
    grep -qE "^#define $macro( |\$)" "$config" || { echo "SDL was configured without $macro" >&2; exit 1; }
  done
else
  for macro in SDL_VIDEO_DRIVER_COCOA SDL_VIDEO_METAL; do
    grep -qE "^#define $macro( |\$)" "$config" || { echo "SDL was configured without $macro" >&2; exit 1; }
  done
fi
cmake --build "$work/build" --config Release -j "$JOBS"
cmake --install "$work/build" --config Release

# The binding is generated from the vendored headers: the build's must be the
# same text.
if ! diff -r --strip-trailing-cr -x ORIGIN "$ROOT/vendor/sdl3/include/SDL3" "$work/prefix/include/SDL3"; then
  echo "the headers of this build differ from vendor/sdl3/include/SDL3" >&2
  exit 1
fi

echo "==> stage $staged into $out"
rm -rf "$out"
mkdir -p "$out"
cp -L "$work/prefix/lib/$built" "$out/$staged"
chmod 755 "$out/$staged"

if [[ "$os" == linux ]]; then
  strip --strip-unneeded "$out/$staged"
  needed="$(readelf -d "$out/$staged" | sed -n 's/.*(NEEDED).*\[\(.*\)\].*/\1/p')"
  echo "==> needs: $(tr '\n' ' ' <<<"$needed")"
  if grep -vE '^(lib(c|m|dl|pthread|rt)\.so\.[0-9]+|ld-linux-(x86-64|aarch64)\.so\.[0-9]+)$' <<<"$needed"; then
    echo "$staged needs a library a plain Linux may lack" >&2
    exit 1
  fi
  echo "==> newest glibc symbol: $(readelf -V "$out/$staged" | grep -oE 'GLIBC_[0-9.]+' | sort -uV | tail -1)"
else
  # Another install name or a strip would break the ad-hoc signature.
  codesign --verify "$out/$staged"
  needed="$(otool -L "$out/$staged" | tail -n +3 | awk '{print $1}')"
  echo "==> needs: $(tr '\n' ' ' <<<"$needed")"
  if grep -vE '^(/System/|/usr/lib/)' <<<"$needed"; then
    echo "$staged needs a library macOS does not have" >&2
    exit 1
  fi
fi
ls -l "$out"
echo "OK: SDL $SDL_VERSION -> $os/$arch"