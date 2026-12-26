# cl-stack-sdl3

[SDL3](https://github.com/libsdl-org/SDL) (windows, input, text input with an input method, clipboard,
cursors, OpenGL ES / Vulkan / Metal surfaces) built from source as
[cl-repository](https://github.com/egao1980/cl-repository) platform overlays, and a CFFI binding
generated from the SDL headers. It is the window layer under `ui-backend-impeller`, the self-drawn
backend of `ui-protocol` (slice UI1 of
[ui.md](https://github.com/egao1980/cl-stack/blob/main/docs/capabilities/ui.md#self-drawn-backend-on-impeller-ui)).
Applications do not call it: they use `ui-protocol`. It is for people who write or debug a UI backend.

**Status:** Windows x86-64 with SBCL. The only overlay built and published is `windows-amd64`; Linux and macOS are not built.

| | |
|--|--|
| ASDF | `cl-stack-sdl3` (and `cl-stack-sdl3/generator`, a development tool) |
| GHCR | `ghcr.io/egao1980/cl-systems/cl-stack-sdl3:3.4.22.3` |
| Version | `3.4.22.3`: SDL 3.4.22 plus the package revision. Revision 1 adds the [layer for a window host](#for-a-window-host), revision 2 [text input with an input method](#text-input-with-an-input-method); revision 3 rebuilds the native library with [one upstream fix](#patches) |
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
| linux, darwin | | later (slice UI6) |

Build options: one shared library, Release, SDL's defaults for the subsystems (OpenGL, OpenGL ES,
Vulkan, HIDAPI on), no static library, no test library, no tests, no examples. On Windows the C runtime
is static, so `SDL3.dll` imports system DLLs only (`KERNEL32 USER32 GDI32 WINMM IMM32 ole32 OLEAUT32
VERSION ADVAPI32 SETUPAPI SHELL32`).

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

- `cl-stack-sdl3.ffi` is generated (`src/bindings.lisp`) and never edited by hand. It covers the 19
  headers a UI backend needs (`(cl-stack-sdl3.generator:bound-headers)`): one function per fixed-arity
  prototype (284 of 296), one constant per enum member and integer macro (`+sdl-event-quit+`,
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
| `(check-sdl3-call value function)` | `value`, or `sdl3-call-error` when a raw call gave NIL or a null pointer |

An event is a fresh plist that starts with `:type`: `:quit`, `:user`, `:window` (with `:event`, such as
`:resized`), `:key-down`, `:key-up`, `:mouse-motion`, `:mouse-button-down`, `:mouse-button-up`,
`:mouse-wheel`, `:text-input`, `:text-editing`, `:text-editing-candidates`, `:system-theme-changed`. Any other is `(:type :unknown :code <the SDL event type>)`. Octets of a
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
  lost. `sdl3-event-watch-error-cause` is the condition, or NIL for an exit. Of several failures the first is
  kept and `sdl3-event-watch-error-others` counts the rest. Restart `continue`: take the event. What nobody
  has read when SDL closes is a `warning` of `close-sdl3`.

**The window.** `window-display-scale` and `window-pixel-density` are rationals, to 1/96 (`5/4`, `2`);
`sdl3-call-error` when SDL says 0, as for no window. `window-size-in-pixels` returns width and height.
`system-theme` is `:light`, `:dark` or NIL.

**The clipboard.** `clipboard-text` is a string, or NIL when there is no text, when it is empty, and when SDL
cannot read it. Line ends are the clipboard's own (CR LF on Windows). Setting NIL or `""` empties it.

**Raw calls.** Around a function of `cl-stack-sdl3.ffi`:

```lisp
(cl-stack-sdl3:check-sdl3-call (cl-stack-sdl3.ffi:sdl-show-window window) "SDL_ShowWindow")
```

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

- SDL belongs to one thread: the one that calls `open-sdl3`. Every other call (generated functions, GL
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

The GUI test opens SDL and creates a hidden window with an OpenGL ES 3.0 context, so it needs a desktop
session and a driver with an ES profile. It is never skipped. The clipboard test puts the text back that it
found, as plain text; it is skipped when the clipboard holds something else than text.
