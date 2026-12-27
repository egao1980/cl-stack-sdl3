# cl-stack-sdl3

[SDL3](https://github.com/libsdl-org/SDL) (windows, input, text input with an input method, clipboard,
cursors, OpenGL ES / Vulkan / Metal surfaces) built from source as
[cl-repository](https://github.com/egao1980/cl-repository) platform overlays, and a CFFI binding
generated from the SDL headers. It is the window layer under `ui-backend-impeller`, the self-drawn
backend of `ui-protocol` (slice UI1 of
[ui.md](https://github.com/egao1980/cl-stack/blob/main/docs/capabilities/ui.md#self-drawn-backend-on-impeller-ui)).
Applications do not call it: they use `ui-protocol`. It is for people who write or debug a UI backend.

**Status:** SBCL on Windows x86-64, Linux x86-64 and arm64 (X11 and Wayland) and macOS arm64. The suite passes on each; the
Linux and hosted macOS runs use software drivers. Up to 3.4.22.3 only the overlay `windows-amd64` is published.

| | |
|--|--|
| ASDF | `cl-stack-sdl3` (and `cl-stack-sdl3/generator`, a development tool) |
| GHCR | `ghcr.io/egao1980/cl-systems/cl-stack-sdl3:3.4.22.4` |
| Version | `3.4.22.4`: SDL 3.4.22 plus the package revision. Revision 1 adds the [layer for a window host](#for-a-window-host), revision 2 [text input with an input method](#text-input-with-an-input-method); revision 3 rebuilds the native library with [one upstream fix](#patches); revision 4 adds the Linux and macOS overlays, the [native handle](#the-native-window), the Metal view, [drag and drop](#drag-and-drop) and [the tray](#the-tray) |
| Tracks | [egao1980/cl-stack#1201](https://github.com/egao1980/cl-stack/issues/1201) |

## Licence and source

The Lisp code is MIT ([LICENSE](LICENSE)). The bundled SDL library is zlib-licensed, with HIDAPI and
yuv2rgb (both BSD 3-clause) compiled in: see [NOTICE](NOTICE) and [LICENSES/](LICENSES).

| | SDL |
|--|--|
| Repository | https://github.com/libsdl-org/SDL |
| Release | `release-3.4.22` |
| Archive | `releases/download/release-3.4.22/SDL3-3.4.22.tar.gz` |
| Size | 15668511 bytes |
| SHA-256 | `60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427` |
| Licence | zlib |

The build script checks the archive against the size and the hash before unpacking it and stops on a
mismatch. No prebuilt binary is taken, nothing else is downloaded, and nothing is installed outside
the checkout.

### Patches

`patches/` holds SDL commits that no release has yet. The build script applies them to the unpacked
archive.

| Patch | What it does | Drop it when |
|-------|--------------|--------------|
| `sdl-973cfb06-close-hotplug-event.patch` | `SDL_Quit` closes the hotplug event. Without it every `open-sdl3` / `close-sdl3` with `:video` leaves one process handle on Windows ([libsdl-org/SDL#17019](https://github.com/libsdl-org/SDL/issues/17019)) | the pin moves past 3.4.22 |

## What is built

| Overlay | File | State |
|---------|------|-------|
| `windows-amd64` | `SDL3.dll` | `scripts/build-sdl3.ps1` (MSVC, static C runtime) |
| `linux-amd64` | `libSDL3.so`, about 4.0 MB | `scripts/build-sdl3.sh`; needs `libc` and `libm` only, glibc 2.35 or newer |
| `linux-arm64` | `libSDL3.so`, about 3.7 MB | the same |
| `darwin-arm64` | `libSDL3.dylib`, 2923920 bytes | `scripts/build-sdl3.sh`; needs system libraries only, macOS 12.0 or newer |

Build options: one shared library, Release, SDL's defaults for the subsystems (OpenGL, OpenGL ES,
Vulkan, HIDAPI on), no static library, no test library, no tests, no examples. On Windows the C runtime
is static, so `SDL3.dll` imports system DLLs only (`KERNEL32 USER32 GDI32 WINMM IMM32 ole32 OLEAUT32
VERSION ADVAPI32 SETUPAPI SHELL32`). On Linux SDL opens the libraries of X11, Wayland, EGL, D-Bus and sound when it
runs, so the overlay loads without them. The sizes are of the builds of 2026-12-27 (Ubuntu 24.04, a hosted macOS runner).
The published Linux overlays are built on Ubuntu 22.04, hence glibc 2.35 (Ubuntu 22.04, Debian 12 and newer). A build on a newer system asks for that system's glibc.

Built on 2026-12-25 with MSVC 19.52 (Visual Studio 2026 Build Tools), CMake and Ninja: `SDL3.dll`,
3012096 bytes, in about 30 seconds.

`vendor/sdl3/include/SDL3/` holds the 75 public headers that build installed (see
`vendor/sdl3/ORIGIN`). The binding is generated from them.

## Loading

```lisp
(asdf:load-system "cl-stack-sdl3")
```

This loads the library by absolute path and checks its version (`SDL_GetVersion`) against the headers
the bindings were generated from. There is no `load-*` or `ensure-*` call to make. The search order is
`$CL_STACK_SDL3_NATIVE`, `native/` (the installed overlay), `lib/<os>-<arch>/` (a checkout). `PATH` and
the system's own SDL are never used.

With no library the load ends in the error `cl-stack-sdl3:sdl3-library-not-found`. Its report names the
platform, the overlay and the files tried. Its restarts are `use-value` (a library file to load),
`cl-stack-sdl3:retry` (search again) and `continue` (go on without the library). A file given to
`use-value` that does not exist signals the error again, with the same restarts.

## Two packages

- `cl-stack-sdl3.ffi` is generated (`src/bindings.lisp`) and never edited by hand. It covers the
  headers a UI backend needs (`(cl-stack-sdl3.generator:bound-headers)`; of some, such as `SDL_surface.h`, only
  the functions named there): one function per fixed-arity prototype (310 of 322), one constant per enum member and integer macro (`+sdl-event-quit+`,
  `+sdlk-return+`), one foreign struct per struct with members and the union `sdl-event`,
  `(sdl3-bindings)` (an alist of C name and symbol in header order) and `(sdl3-header-version)`.
  - Names: `SDL_CreateWindow` is `sdl-create-window`, `SDL_GL_CreateContext` is
    `sdl-gl-create-context`, `SDL_FRect` is `(:struct sdl-f-rect)`. Slots are keywords: `windowID` is
    `:window-id`.
  - Prototypes with `...` or a `va_list` (`SDL_Log`, `SDL_SetError`, 12 in all) are not bound.
  - Types: `bool` is T / NIL; a `const char *` parameter or result is `:string` (NULL reads as NIL; to
    pass NULL, pass `(cffi:null-pointer)`); every other pointer, handle and callback is `:pointer`. A
    `char *` result without `const` (`SDL_GetClipboardText`) is a `:pointer` the caller frees with
    `sdl-free`. A pointer member of a struct is always `:pointer`.
  - String macros (`SDL_HINT_*`, `SDL_PROP_*`) and function-like macros have no constant: write the
    string or the arithmetic.
- `cl-stack-sdl3` is written by hand:

| Name | Does |
|------|------|
| `(sdl3-platform)` | the overlay pair of this image, such as `"windows-amd64"` |
| `(sdl3-library-path)` | the library file that was loaded, or NIL |
| `(load-sdl3-library &key directory)` | loads the library and returns its path; with `directory`, looks only there |
| `(check-sdl3-version &optional expected)` | the library's version when it equals `expected`, else `sdl3-version-mismatch` (restart `continue`) |
| `(open-sdl3 &key subsystems)`, `(close-sdl3)` | `SDL_Init` (default `(:video :events)`) and `SDL_Quit`; T when they changed the state. `open-sdl3` signals `sdl3-call-error` with SDL's message when SDL cannot start |
| `(with-sdl3-float-traps &body)`, `(call-with-sdl3-float-traps thunk)` | run with `:invalid :divide-by-zero :overflow :inexact` masked |
| `(sdl3-main-thread-p)` | T on the thread that opened SDL |
| `(poll-event)` | the next event, or NIL |
| `(wait-event &optional timeout-ms)` | the next event, waiting for one; NIL after the timeout |
| `(push-user-event &key code)` | queues a user event; wakes a `wait-event` from another thread |
| `(add-event-watch function)`, `(remove-event-watch token)` | calls `function` with each event as SDL queues it: see [For a window host](#for-a-window-host) |
| `(system-theme)`, `(window-display-scale window)`, `(window-pixel-density window)`, `(window-size-in-pixels window)` | what SDL knows of the system and a window |
| `(clipboard-text)`, `(setf clipboard-text)` | the clipboard's text |
| `(start-text-input window &key type multiline)`, `(stop-text-input window)`, `(text-input-active-p window)`, `(clear-composition window)`, `(set-text-input-area window x y width height &key cursor)`, `(text-input-area window)` | see [Text input with an input method](#text-input-with-an-input-method) |
| `(window-native-handle window)`, `(create-metal-view window)`, `(metal-view-layer view)`, `(destroy-metal-view view)` | see [The native window](#the-native-window) |
| `(create-tray pixels width height &key tooltip)` and the rest | see [The tray](#the-tray) |
| `(check-sdl3-call value function)` | `value`, or `sdl3-call-error` when a raw call gave NIL or a null pointer |

An event is a fresh plist that starts with `:type`: `:quit`, `:user`, `:window` (with `:event`, such as
`:resized`), `:key-down`, `:key-up`, `:mouse-motion`, `:mouse-button-down`, `:mouse-button-up`,
`:mouse-wheel`, `:text-input`, `:text-editing`, `:text-editing-candidates`, `:system-theme-changed`, `:drop-begin`, `:drop-position`, `:drop-file`, `:drop-text`, `:drop-complete`. Any other is `(:type :unknown :code <the SDL event type>)`. Octets of a
text that are not UTF-8 read as U+FFFD.

- `:mod` is on key events and on the pointer's (motion, buttons, wheel). SDL's pointer events carry no
  modifiers: there it is `SDL_GetModState` at the moment the plist is made.
- `:character` on key events is the graphic character the keyboard layout gives for the key with the
  modifiers of the event, else NIL: Shift with 1 is `#\!` on a US layout, Enter and F1 are NIL. Ctrl
  changes nothing. A dead key gives its accent. NIL too for a key that gives several characters, and in an
  event watch on another thread than SDL's.
- `(:type :system-theme-changed :theme :light)`, or `:dark`, or NIL when SDL does not know.

- `poll-event` and `(wait-event 0)` return NIL only when the queue is empty.
- A `timeout-ms` that is negative or not an integer is a `type-error`. So is an empty `subsystems` list,
  or a name in it that is not an SDL subsystem.
- When SDL gives no reason for a failure, the message of `sdl3-call-error` is `"no message from SDL"`.
  `push-user-event` clears the thread's `SDL_GetError` text first, so an older message is not reported.
- One image holds one SDL library: asking for a second, different file is an `sdl3-error`. The loaded file
  under another spelling of its case is the same file on Windows.

```lisp
(cl-stack-sdl3:open-sdl3 :subsystems '(:events))
(cl-stack-sdl3:push-user-event :code 42)
(cl-stack-sdl3:wait-event 1000)   ; => (:TYPE :USER :CODE 42 :WINDOW-ID 0)
(cl-stack-sdl3:close-sdl3)
```

## For a window host

**Event watches.** `(add-event-watch function)` has `function` called with each event, the plist `poll-event`
would give, when SDL queues it. This is the way to draw while Windows holds the thread in its own loop, as
when a person drags the edge of the window. It returns a token for `remove-event-watch`, which is T when the
watch was there and NIL (nothing done) when not. `close-sdl3` removes what is left. A token is never used
again. `add-event-watch` while SDL is closed is an `sdl3-call-error`.

- The function runs on the thread that queues the event, inside SDL's call, with the float traps masked.
  SDL holds a lock then: do not wait there for a thread that queues events or removes watches.
- It may queue events (it is called again, inside itself), add watches and remove them, itself too. It cannot
  close SDL: `close-sdl3` signals an `sdl3-call-error` there.
- **No error crosses C.** A serious condition, or a non-local exit (`throw`, `return-from`, the end of the
  thread), ends that call of the function; SDL goes on and the watch stays. The failure is kept, and the next
  `poll-event` or `wait-event` signals it as `sdl3-event-watch-error`, before it takes an event, so none is
  lost. `sdl3-event-watch-error-cause` is the condition; for an exit it is NIL, or on Miser the
  `control-error` with which it refuses to unwind through C. Of several failures the first is
  kept and `sdl3-event-watch-error-others` counts the rest. Restart `continue`: take the event. What nobody
  has read when SDL closes is a `warning` of `close-sdl3`. The function of a tray's entry is treated the same, with
  `sdl3-tray-error`; both are `sdl3-callback-error` (`sdl3-callback-error-cause`, `sdl3-callback-error-others`).

**The window.** `window-display-scale` and `window-pixel-density` are rationals, to 1/96 (`5/4`, `2`);
`sdl3-call-error` when SDL says 0, as for no window. `window-size-in-pixels` returns width and height.
`system-theme` is `:light`, `:dark` or NIL.

**The clipboard.** `clipboard-text` is a string, or NIL when there is no text, when it is empty, and when SDL
cannot read it. Line ends are the clipboard's own (CR LF on Windows). Setting NIL or `""` empties it.

**Raw calls.** Around a function of `cl-stack-sdl3.ffi`:

```lisp
(cl-stack-sdl3:check-sdl3-call (cl-stack-sdl3.ffi:sdl-show-window window) "SDL_ShowWindow")
```

## The native window

`(window-native-handle window)` is a plist, for a graphics or accessibility library that wants the system's window:

| Driver | Result |
|--------|--------|
| Windows | `(:kind :win32 :window HWND)` |
| macOS | `(:kind :cocoa :window NSWindow*)` |
| X11 | `(:kind :x11 :window XID :display Display*)`; the XID is an integer |
| Wayland | `(:kind :wayland :window wl_surface* :display wl_display*)` |
| any other (`dummy`, `offscreen`) | NIL |

All but the XID are CFFI pointers. They belong to SDL and are good until the window is destroyed. `:kind` says at run time
which of the two Linux drivers is in use.

`(create-metal-view window)` puts a view with a `CAMetalLayer` into a window on macOS, `(metal-view-layer view)` is the pointer to the
layer, `(destroy-metal-view view)` takes the view away and returns T. Destroy it before the window. On another system
`create-metal-view` is an `sdl3-call-error`.

## Drag and drop

What a person drags onto a window comes as events, in this order:

- `(:type :drop-begin :window-id N)`
- `(:type :drop-position :window-id N :x X :y Y)`, as the pointer moves
- `(:type :drop-file :window-id N :x X :y Y :path STRING)`, one for each file, or
  `(:type :drop-text :window-id N :x X :y Y :text STRING)`
- `(:type :drop-complete :window-id N :x X :y Y)`

The strings are copies: SDL's own are gone at the next event. A path is decoded as UTF-8; a Linux file name that is not UTF-8
has U+FFFD in it and does not name the file any more. The tests queue these events themselves: no real drag was tested.

## The tray

```lisp
(let* ((tray (cl-stack-sdl3:create-tray pixels 32 32 :tooltip "Mail"))   ; RGBA octets, 4 for each pixel
       (more (cl-stack-sdl3:add-tray-entry tray "More" :kind :submenu)))
  (cl-stack-sdl3:add-tray-entry tray "Open" :function (lambda (entry) (declare (ignore entry)) (open-mail)))
  (cl-stack-sdl3:add-tray-entry tray nil :kind :separator)
  (cl-stack-sdl3:add-tray-entry more "Sound" :kind :checkbox :checked t
                                :function (lambda (entry) (sound (cl-stack-sdl3:tray-entry-checked-p entry)))))
```

| Name | Does |
|------|------|
| `(create-tray pixels width height &key tooltip)` | shows an icon and returns a `tray`. `pixels` is a vector of octets, R G B A, rows from the top, exactly 4 × width × height |
| `(set-tray-icon tray pixels width height)`, `(tray-tooltip tray)` (`setf`; a string or NIL) | change it |
| `(destroy-tray tray)` | T, or NIL when it was destroyed before |
| `(add-tray-entry parent label &key kind checked enabled function)` | adds a `tray-entry` at the end of a tray's menu or of a submenu. `kind` is `:button` (the default), `:checkbox`, `:submenu` or `:separator` (label NIL) |
| `(remove-tray-entry entry)` | with what is in it; T, or NIL when it was gone |
| `(tray-entries parent)`, `(tray-entry-kind entry)` | read the menu |
| `(tray-entry-label entry)`, `(tray-entry-checked-p entry)`, `(tray-entry-enabled-p entry)`, `(tray-entry-function entry)` | read and `setf` |
| `(click-tray-entry entry)` | does what a person's selection does: T, or NIL and nothing when the entry is disabled |

- SDL's thread only, with `:video` open. The menu lives from `poll-event` or `wait-event`; an entry's function runs inside them, with
  the entry as its argument and the float traps masked. A checkbox has its new state by then.
- The function may change the menu, remove its own entry and destroy the tray. It cannot close SDL. **No error crosses C**: see
  the event watches above; the condition is `sdl3-tray-error`.
- Nothing is called after `remove-tray-entry` or `destroy-tray`. `close-sdl3` destroys the trays that are left. A destroyed tray or a
  removed entry is an `sdl3-call-error` that says so.
- After the last tray SDL queues a `:quit` event when no window is shown. The hint `SDL_QUIT_ON_LAST_WINDOW_CLOSE` set to `0` stops that.

| System | What SDL 3.4.22 does there (read in its source) |
|--------|------|
| Windows | the notification area |
| macOS | the menu bar; the icon is scaled to 22 × 22. `create-tray` brings the program to the front. SDL enables and disables checkboxes only: for another entry the binding makes it anew in its place |
| Linux | needs GTK 3 (`libgtk-3.so.0`, `libgdk-3.so.0`) and `libayatana-appindicator3.so.1` or `libappindicator3.so.1`, opened by the first `create-tray`. Without them it is an `sdl3-call-error` with the message `Could not load AppIndicator libraries` or `Could not load GTK libraries`; the program can go on without a tray. The desktop must show app indicators too (GNOME needs an extension), and SDL cannot tell when it does not. There is no tooltip. The icon is written to a file in the user's cache directory |

## Platforms

| | Windows | macOS | Linux, X11 | Linux, Wayland |
|--|--|--|--|--|
| Thread | any one thread | the first thread of the process: elsewhere `open-sdl3` with `:video` is an `sdl3-call-error` | any one thread | any one thread |
| OpenGL ES | WGL when the driver has an ES profile, else EGL | none: a window with an ES context fails with `Could not initialize OpenGL / GLES library`. Use Metal | GLX; EGL with the hint `SDL_VIDEO_FORCE_EGL` | EGL always |
| Density and scale | density 1; the scale is the display's | both are the screen's backing scale (2 on Retina) for a window with `SDL_WINDOW_HIGH_PIXEL_DENSITY`, else 1 | density 1; the scale comes from `SDL_VIDEO_X11_SCALING_FACTOR`, the desktop's settings, `Xft.dpi` or `GDK_SCALE` | density above 1 only for a window with `SDL_WINDOW_HIGH_PIXEL_DENSITY` |
| New size | before `sdl-set-window-size` returns | the same | when the server has answered: `sdl-sync-window` waits | before it returns |

- **EGL on X11.** `(cl-stack-sdl3.ffi:sdl-set-hint "SDL_VIDEO_FORCE_EGL" "1")` before `open-sdl3`: the video driver reads it when it starts, and
  `close-sdl3` forgets it. `sdl-egl-get-current-display` is a null pointer under GLX. A renderer that takes EGL images needs this.
- **A hidden window** gets its size, density, scale and native handle on every system, and `:resized` when its size changes. It gets no
  focus, so no key or text, and nothing asks to draw it. On Wayland the compositor does not know it before it is shown.
- **macOS, the Dock.** SDL makes the program a normal one, with a Dock icon, and brings it to the front when video starts. The hint (or
  environment variable) `SDL_MAC_BACKGROUND_APP` set to `1` stops both.
- **Wayland, the clipboard.** A program can set it only when the compositor has given it a seat (a keyboard or a pointer). Without one
  `(setf clipboard-text)` is an `sdl3-call-error`.
- A hint in the environment wins over `sdl-set-hint`, which returns NIL then. `sdl-set-hint-with-priority` with `+sdl-hint-override+` wins over both.

## Text input with an input method

```lisp
(cl-stack-sdl3.ffi:sdl-set-hint "SDL_IME_IMPLEMENTED_UI" "composition")   ; before the first start
(cl-stack-sdl3:start-text-input window :type :text :multiline t)
(cl-stack-sdl3:set-text-input-area window 20 40 300 24 :cursor 57)
(cl-stack-sdl3:poll-event)
;; => (:TYPE :TEXT-EDITING :WINDOW-ID 3 :TEXT "かな" :START 2 :LENGTH 0)
(cl-stack-sdl3:stop-text-input window)
```

Each function is for SDL's thread only and signals `sdl3-call-error` when SDL refuses. All but
`text-input-active-p` and `text-input-area` return T.

- `start-text-input`: `:type` is `:text` (the default), `:name`, `:email`, `:username`, `:password`,
  `:password-visible`, `:number`, `:number-password` or `:number-password-visible`; another is a
  `type-error`. Called again while text input is on, it changes the type.
- `stop-text-input` cancels a composition; `clear-composition` does only that. Stop before you destroy the
  window: Windows asks that the input scope be removed first.
- `text-input-area` returns five values: x, y, width, height, cursor.
- **The type on Windows.** SDL 3.4.22 ignores it there, so `start-text-input` also calls `SetInputScope` of
  `msctf.dll`: `IS_PASSWORD` for the four password types, `IS_NUMBER` for `:number`, else `IS_DEFAULT`. A
  refusal is an `sdl3-call-error` with the function `"SetInputScope"` and the HRESULT as its message; SDL is
  not called then. What an input method does with the scope is not tested.

The events:

- `(:type :text-editing :window-id N :text STRING :start N :length N)`: the composition so far. `:start` and
  `:length` (the selected part; the cursor when the length is 0) count characters, code points; NIL when SDL does
  not know. An empty text says that the composition is over.
- `(:type :text-editing-candidates :window-id N :candidates (STRING…) :selected N :horizontal BOOLEAN)`:
  `:selected` is an index or NIL. No candidates: the list is closed. On Windows SDL puts a number and a space
  before each text (`"1 候補"`).

What SDL 3.4.22 does on Windows (read in its source, `SDL_windowskeyboard.c` and `SDL_keyboard.c`):

- A window gets text events only while text input is on for it **and** it has the keyboard focus. A hidden
  window gets none.
- The hint `SDL_IME_IMPLEMENTED_UI` is read once, at the first start or stop of text input after `open-sdl3`.
  Without `composition` in it the input method draws its own composition, no `:text-editing` comes, and
  the committed text comes as `:text-input` events of one character each. `candidates` in it does the same for the
  list of candidates.
- With `composition`, a commit is `:text-editing` with `""`, then `:text-input` with the text, then perhaps a
  `:text-editing` with the next composition. A cancel is `:text-editing` with `""` (it can come twice) and no
  `:text-input`.

## Threading

- SDL belongs to one thread: the one that calls `open-sdl3`; on macOS that is the first thread of the process. Every other call (generated functions, GL
  calls, `poll-event`, `wait-event`, `close-sdl3`) comes from that thread. The binding does not check
  this.
- `push-user-event`, `sdl3-main-thread-p`, `add-event-watch` and `remove-event-watch` are the calls other
  threads may make.
- Mask float traps around each call into SDL or GL (`with-sdl3-float-traps`). The functions of
  `cl-stack-sdl3` mask their own. The generated functions are raw calls: they mask nothing and check no
  error.

## Build the native library locally

```powershell
.\scripts\build-sdl3.ps1                   # -> lib\windows-amd64\SDL3.dll
```

```sh
./scripts/build-sdl3.sh                    # Linux, macOS -> lib/<os>-<arch>/
```

On Linux it needs the development packages that `.github/workflows/platforms.yml` installs, and stops when SDL was configured
without X11, Wayland or EGL.

## Re-run the generator

After a pin change, replace the headers under `vendor/sdl3/include/SDL3/` (unmodified, with `ORIGIN`),
then:

```lisp
(asdf:load-system "cl-stack-sdl3/generator")
(cl-stack-sdl3.generator:write-bindings-file)   ; replaces src/bindings.lisp
```

Commit the headers and `src/bindings.lisp` together. A test fails when the committed file is not the
generator's output. The generator needs no compiler and no network. It reads both branches of every
`#if`; where they define a type twice, the first one counts (SDL writes the 64-bit one first). A type
it does not know is an error. So are a block of declarations whose opening it cannot read (a stray word
before `extern "C" {`), a callback parameter that itself takes `...` or a `va_list`, an enum member that
is no `int`, and a constant that does not fit its C type.

## Known limits

- The tray: a person's click was never tested on macOS and Linux, only SDL's own `SDL_ClickTrayEntry`. On Windows a selection is
  tested as the message Windows sends. Entries go at the end of a menu only: on Windows SDL 3.4.22 misplaces a submenu that is
  inserted elsewhere (read in its source, `SDL_tray.c`).
- `SDL_GetTrayEntryEnabled` is always false on Windows; `tray-entry-enabled-p` does not use it.
- SDL 3.4.22 on Windows keeps the input method's state for one window: the first that starts or stops text
  input. In a second window `clear-composition` and `stop-text-input` act on the first one's input method, so
  stopping text input there turns the input method off in the first (read in its source, `IME_SetWindow`).
- When a watch queues an event and then removes a watch in the same call, SDL 3.4.22 can leave out one of
  the watches behind it for that event and call another twice (read in its source, `SDL_eventwatch.c`).
- Two different definitions of one type (under `#if`, or in two headers) are not reported: the first one
  counts, in file-name order.
- A macro that names a constant defined further down gets no constant, and `#undef` is ignored. Neither
  occurs in the bound headers of SDL 3.4.22.
- The generator does not know the C type of a constant used by name, nor 32-bit unsigned overflow: only
  the 64-bit range is checked there.
- An unknown all-capital `SDL_` type is taken for an annotation: the generator still stops, but its
  message names the next word.
- If two `SDL_EVENT_WINDOW_*` members had one value, the `:event` keyword could be either. SDL 3.4.22 has
  none but `FIRST` and `LAST`, which are left out.
- `open-sdl3` checks `subsystems` even when SDL is open already.
- The condition for a second library file has no exported name: handle `sdl3-error`.

## Tests

```sh
cl-repo test       # Linux, macOS
cl-repo.cmd test   # Windows
```

The GUI test opens SDL and creates a hidden window, with an OpenGL ES 3.0 context except on macOS, so it needs a desktop
session and a driver with an ES profile. It is never skipped. The clipboard test puts the text back that it
found, as plain text; it is skipped when the clipboard holds something else than text.

No test shows anything to a person. The tray cases run on a private desktop on Windows (`cl-stack-accesskit/desktop`, a dependency of the
tests there only). On macOS and Linux they run where `CL_STACK_UI_MAY_SHOW` is `1`, as on a hosted runner, and are skipped elsewhere; so is
the clipboard case on a Mac. Linux and macOS are tested by hand:

```sh
gh workflow run platforms.yml -f legs='["linux-amd64-x11","linux-arm64-wayland","darwin-arm64-hosted"]'
```
