(defpackage #:cl-stack-sdl3
  (:use #:cl)
  (:documentation "SDL3 binding for cl-stack UI backends: library loading, conditions, the session and events as Lisp values, and what a window host needs. The generated functions are in CL-STACK-SDL3.FFI. Apps do not call it.")
  (:export
   ;; the native library
   #:sdl3-platform
   #:sdl3-library-path
   #:load-sdl3-library
   #:check-sdl3-version
   ;; conditions and the one restart name CL does not have
   #:sdl3-error
   #:sdl3-library-not-found
   #:sdl3-library-not-found-platform
   #:sdl3-library-not-found-overlay
   #:sdl3-library-not-found-tried
   #:sdl3-version-mismatch
   #:sdl3-version-mismatch-expected
   #:sdl3-version-mismatch-actual
   #:sdl3-call-error
   #:sdl3-call-error-function
   #:sdl3-call-error-message
   #:sdl3-callback-error
   #:sdl3-callback-error-cause
   #:sdl3-callback-error-others
   #:sdl3-event-watch-error
   #:sdl3-event-watch-error-cause
   #:sdl3-event-watch-error-others
   #:sdl3-tray-error
   #:retry
   ;; session
   #:open-sdl3
   #:close-sdl3
   #:call-with-sdl3-float-traps
   #:with-sdl3-float-traps
   #:sdl3-main-thread-p
   #:check-sdl3-call
   ;; events
   #:poll-event
   #:wait-event
   #:push-user-event
   #:add-event-watch
   #:remove-event-watch
   ;; the system, a window, the clipboard
   #:system-theme
   #:window-display-scale
   #:window-pixel-density
   #:window-size-in-pixels
   #:window-native-handle
   #:create-metal-view
   #:metal-view-layer
   #:destroy-metal-view
   #:clipboard-text
   ;; text input with an input method
   #:start-text-input
   #:stop-text-input
   #:text-input-active-p
   #:clear-composition
   #:set-text-input-area
   #:text-input-area
   ;; the tray
   #:tray
   #:create-tray
   #:destroy-tray
   #:set-tray-icon
   #:tray-tooltip
   #:tray-entry
   #:add-tray-entry
   #:remove-tray-entry
   #:tray-entries
   #:tray-entry-kind
   #:tray-entry-label
   #:tray-entry-checked-p
   #:tray-entry-enabled-p
   #:tray-entry-function
   #:click-tray-entry))
