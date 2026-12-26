(in-package #:cl-stack-sdl3)

;;; What a window host asks SDL about its window, and the clipboard's text. On SDL's thread.

(defun window-ratio (window function name)
  "What FUNCTION, the binding of the C function NAME, gives for WINDOW, as a rational to
1/96. SDL3-CALL-ERROR when it is not a number above 0."
  (with-sdl3-float-traps
    (cl-stack-sdl3.ffi:sdl-clear-error)
    (let ((ratio (funcall function window)))
      ;; a window of no width has a density that is infinite or no number
      (if (or (float-features:float-nan-p ratio)
              (float-features:float-infinity-p ratio)
              (<= ratio 0))
          (call-error name)
          (/ (round (* 96 (rational ratio))) 96)))))

(defun window-display-scale (window)
  "How large WINDOW's content should be: SDL_GetWindowDisplayScale as a rational to 1/96,
such as 5/4. SDL3-CALL-ERROR when SDL says 0, as it does for no window."
  (window-ratio window #'cl-stack-sdl3.ffi:sdl-get-window-display-scale "SDL_GetWindowDisplayScale"))

(defun window-pixel-density (window)
  "The pixels of WINDOW one SDL coordinate has: SDL_GetWindowPixelDensity as a rational to
1/96. SDL3-CALL-ERROR when SDL says 0, as it does for no window."
  (window-ratio window #'cl-stack-sdl3.ffi:sdl-get-window-pixel-density "SDL_GetWindowPixelDensity"))

(defun window-size-in-pixels (window)
  "The width and the height of WINDOW's content in pixels, as two values."
  (with-sdl3-float-traps
    (cffi:with-foreign-objects ((width :int) (height :int))
      (check-sdl3-call (cl-stack-sdl3.ffi:sdl-get-window-size-in-pixels window width height)
                       "SDL_GetWindowSizeInPixels")
      (values (cffi:mem-ref width :int) (cffi:mem-ref height :int)))))

(defun clipboard-text ()
  "The clipboard's text, or NIL when it has none or SDL cannot read it. Line ends are the
clipboard's own: CR LF on Windows."
  (with-sdl3-float-traps
    (let ((pointer (cl-stack-sdl3.ffi:sdl-get-clipboard-text)))
      (unwind-protect
           (let ((text (utf-8-text pointer)))
             (when (plusp (length text)) text))
        (cl-stack-sdl3.ffi:sdl-free pointer)))))

(defun (setf clipboard-text) (text)
  "Put the string TEXT on the clipboard. NIL and \"\" empty it. C ends a string at the first
NUL, and so does this. SDL3-CALL-ERROR when SDL refuses."
  (check-type text (or null string))
  (with-sdl3-float-traps
    (cffi:with-foreign-string (pointer (or text "") :encoding :utf-8)
      (check-sdl3-call (cl-stack-sdl3.ffi:sdl-set-clipboard-text pointer) "SDL_SetClipboardText")))
  text)
