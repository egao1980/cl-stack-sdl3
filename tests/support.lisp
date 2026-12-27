(in-package #:cl-stack-sdl3/tests)

;;; Helpers of the contract tests (slice UI1). They use public names only:
;;; the exports of cl-stack-sdl3, cl-stack-sdl3.ffi and cl-stack-sdl3.generator.
;;; What the headers say is read here from the vendored files, by a scanner of
;;; its own, so the tests do not take the generator's word for it.

(defparameter *supported-platforms* '("windows-amd64" "linux-amd64" "linux-arm64" "darwin-arm64")
  "The pairs cl-stack-sdl3 ships an overlay for.")

(defun may-show-p ()
  "True where nobody looks at the screen, as on a hosted runner: CL_STACK_UI_MAY_SHOW is 1.
Cases that show something or take the focus run only there."
  (equal "1" (uiop:getenv "CL_STACK_UI_MAY_SHOW")))

;; On a person's Mac the suite is a background program: no Dock icon, and SDL does not
;; bring it to the front when it opens. SDL reads its hints from the environment too, and
;; there SDL_Quit does not forget them.
(when (and (uiop:os-macosx-p) (not (may-show-p)))
  (setf (uiop:getenv "SDL_MAC_BACKGROUND_APP") "1"))

(defparameter *bound-headers*
  '(("SDL_stdinc.h" "SDL_malloc" "SDL_free" "SDL_StepUTF8" "SDL_StepBackUTF8" "SDL_UCS4ToUTF8")
    "SDL_error.h" "SDL_version.h" "SDL_log.h" "SDL_hints.h" "SDL_properties.h"
    "SDL_init.h" "SDL_timer.h" "SDL_rect.h" "SDL_video.h" "SDL_scancode.h"
    "SDL_keycode.h" "SDL_keyboard.h" "SDL_mouse.h" "SDL_events.h"
    "SDL_clipboard.h" "SDL_dialog.h" "SDL_vulkan.h" "SDL_metal.h"
    ("SDL_pixels.h" "SDL_GetPixelFormatForMasks")
    ("SDL_surface.h" "SDL_CreateSurfaceFrom" "SDL_DestroySurface")
    "SDL_tray.h")
  "The headers the binding covers, in binding order. A string is a whole
header; a list is a header and the only functions taken from it.")

(defvar *zero* 0d0
  "A zero the compiler cannot fold, for the float-trap test.")

(defconstant +gl-version+ #x1F02
  "GL_VERSION of the OpenGL headers: the name glGetString takes.")

(defun system-file (relative)
  (asdf:system-relative-pathname "cl-stack-sdl3" relative))

;;; --- the vendored headers, read by the tests themselves ---

(defun header-file (name)
  (system-file (format nil "vendor/sdl3/include/SDL3/~A" name)))

(defun strip-comments (text)
  "TEXT without C comments and carriage returns. String literals are copied."
  (with-output-to-string (out)
    (let ((index 0) (end (length text)))
      (flet ((at-p (string)
               (let ((stop (+ index (length string))))
                 (and (<= stop end) (string= string text :start2 index :end2 stop)))))
        (loop while (< index end)
              do (let ((char (char text index)))
                   (cond ((char= char #\Return) (incf index))
                         ((at-p "/*")
                          (let ((close (search "*/" text :start2 (+ index 2))))
                            (write-char #\Space out)
                            (setf index (if close (+ close 2) end))))
                         ((at-p "//")
                          (setf index (or (position #\Newline text :start index) end)))
                         ((char= char #\")
                          (let ((close (loop for scan = (1+ index) then (1+ scan)
                                             while (< scan end)
                                             do (case (char text scan)
                                                  (#\\ (incf scan))
                                                  (#\" (return scan)))
                                             finally (return (1- end)))))
                            (write-string text out :start index :end (1+ close))
                            (setf index (1+ close))))
                         (t (write-char char out) (incf index)))))))))

(defun header-text (name)
  (strip-comments (uiop:read-file-string (header-file name) :external-format :utf-8)))

(defun c-name-char-p (char)
  (or (alphanumericp char) (char= char #\_)))

(defun prefix-p (prefix string)
  (and (<= (length prefix) (length string))
       (string= prefix string :end2 (length prefix))))

(defun declared-prototypes (name)
  "Every 'extern SDL_DECLSPEC' prototype of header NAME as (C-NAME . KIND), in
header order. KIND is :variadic (an ellipsis), :va-list (a va_list parameter)
or :fixed. A prototype may run over several lines."
  (let ((text (header-text name)) (marker "extern SDL_DECLSPEC"))
    (loop for start = (search marker text) then (search marker text :start2 end)
          while start
          for end = (position #\; text :start start)
          collect (let* ((statement (subseq text start end))
                         (paren (position #\( statement))
                         (last (position-if #'c-name-char-p statement :end paren :from-end t))
                         (first (position-if-not #'c-name-char-p statement :end (1+ last) :from-end t)))
                    (cons (subseq statement (1+ first) (1+ last))
                          (cond ((search "..." statement) :variadic)
                                ((search "va_list" statement) :va-list)
                                (t :fixed)))))))

(defvar *header-prototypes* nil
  "What HEADER-PROTOTYPES read, kept for the run: the headers do not change under it.")

(defun header-prototypes ()
  "The prototypes the binding looks at, as (C-NAME . KIND): those of each bound
header in *BOUND-HEADERS* order, and of a partly bound header only the named ones."
  (or *header-prototypes*
      (setf *header-prototypes*
            (loop for entry in *bound-headers*
                  append (if (consp entry)
                             (remove-if-not (lambda (prototype)
                                              (member (car prototype) (rest entry) :test #'string=))
                                            (declared-prototypes (first entry)))
                             (declared-prototypes entry))))))

(defun c-names-of-kind (&rest kinds)
  (loop for (name . kind) in (header-prototypes)
        when (member kind kinds) collect name))

(defun unbound-c-names ()
  "The prototypes the rule skips: variadic ones and those that take a va_list."
  (c-names-of-kind :variadic :va-list))

(defun fixed-c-names ()
  (c-names-of-kind :fixed))

(defun header-integer-macro (header name)
  "The value of '#define NAME <decimal>' in HEADER, or NIL."
  (let* ((text (header-text header))
         (define (search (format nil "#define ~A " name) text)))
    (and define
         (let ((start (position-if #'digit-char-p text :start (+ define 8 (length name)))))
           (parse-integer text :start start :junk-allowed t)))))

(defun header-version ()
  "SDL_MAJOR_VERSION.SDL_MINOR_VERSION.SDL_MICRO_VERSION of the vendored SDL_version.h."
  (format nil "~D.~D.~D"
          (header-integer-macro "SDL_version.h" "SDL_MAJOR_VERSION")
          (header-integer-macro "SDL_version.h" "SDL_MINOR_VERSION")
          (header-integer-macro "SDL_version.h" "SDL_MICRO_VERSION")))

(defun quoted (name)
  (format nil "\"~A\"" name))

;;; --- the generated package, by name ---

(defun bound-c-names ()
  (mapcar #'car (ffi:sdl3-bindings)))

(defun ffi-symbol (name)
  "The external symbol NAME of CL-STACK-SDL3.FFI, or NIL."
  (multiple-value-bind (symbol status) (find-symbol name '#:cl-stack-sdl3.ffi)
    (and (eq status :external) symbol)))

(defun source-files ()
  (directory (merge-pathnames "**/*.lisp" (system-file "src/"))))

;;; --- files and directories ---

(defun fresh-directory (prefix)
  (let ((directory (merge-pathnames
                    (format nil "~A-~36R/" prefix (random (expt 36 8) (make-random-state t)))
                    (uiop:temporary-directory))))
    (ensure-directories-exist directory)
    (truename directory)))

(defun call-with-empty-directory (function)
  "Call FUNCTION with the truename of a new empty directory, removed afterwards."
  (let ((directory (fresh-directory "cl-stack-sdl3-empty")))
    (unwind-protect (funcall function directory)
      (uiop:delete-empty-directory directory))))

(defun call-with-include-directory (headers function)
  "Call FUNCTION with a new include directory. HEADERS is a list of
(FILE-NAME LINE...): each becomes SDL3/FILE-NAME under it."
  (let* ((directory (fresh-directory "cl-stack-sdl3-include"))
         (sdl3 (merge-pathnames "SDL3/" directory)))
    (unwind-protect
         (progn
           (ensure-directories-exist sdl3)
           (loop for (name . lines) in headers
                 do (with-open-file (out (merge-pathnames name sdl3)
                                         :direction :output :external-format :utf-8)
                      (dolist (line lines)
                        (write-string line out)
                        (write-char #\Newline out))))
           (funcall function directory))
      (uiop:delete-directory-tree directory :validate (constantly t) :if-does-not-exist :ignore))))

(defun overlay-directories ()
  "Where the contract lets the library come from: $CL_STACK_SDL3_NATIVE, native/, lib/<platform>/."
  (remove nil
          (list (let ((override (uiop:getenvp "CL_STACK_SDL3_NATIVE")))
                  (and override (probe-file (uiop:ensure-directory-pathname override))))
                (probe-file (system-file "native/"))
                (probe-file (system-file (format nil "lib/~A/" (sdl3:sdl3-platform)))))))

;;; --- an SDL session on the current thread ---

(defun call-in-sdl3 (subsystems thunk)
  "Call THUNK between OPEN-SDL3 with SUBSYSTEMS and CLOSE-SDL3, float traps
masked, on this thread. When SDL cannot start, OPEN-SDL3 signals
SDL3-CALL-ERROR and the test fails: never a skip."
  (sdl3:call-with-sdl3-float-traps
   (lambda ()
     (sdl3:open-sdl3 :subsystems subsystems)
     (unwind-protect (funcall thunk)
       (sdl3:close-sdl3)))))

(defun video-driver ()
  "The name of the video driver SDL runs with: windows, cocoa, x11, wayland."
  (ffi:sdl-get-current-video-driver))

(defun set-slots (pointer type &rest names-and-values)
  "Store each value in the slot of that name of the foreign TYPE at POINTER."
  (loop for (name value) on names-and-values by #'cddr
        do (setf (cffi:foreign-slot-value pointer type name) value))
  pointer)

(defun call-with-event (function)
  "Call FUNCTION with a zeroed foreign SDL_Event, freed afterwards."
  (cffi:with-foreign-object (event '(:union ffi:sdl-event))
    (dotimes (index 128)
      (setf (cffi:mem-aref event :uint8 index) 0))
    (funcall function event)))

(defun describe-event (type &rest names-and-values)
  "What SDL itself reads (SDL_GetEventDescription) from an event whose slots
were written through the generated struct TYPE."
  (call-with-event
   (lambda (event)
     (apply #'set-slots event type names-and-values)
     (cffi:with-foreign-object (buffer :char 512)
       (ffi:sdl-get-event-description event buffer 512)
       (cffi:foreign-string-to-lisp buffer :encoding :utf-8)))))

(defun push-event (type &rest names-and-values)
  "SDL_PushEvent of an event whose slots were written through the generated
struct TYPE. True when SDL took it."
  (call-with-event
   (lambda (event)
     (apply #'set-slots event type names-and-values)
     (ffi:sdl-push-event event))))

(defun drain-events ()
  "Every event POLL-EVENT has, oldest first, until it returns NIL."
  (loop for event = (sdl3:poll-event)
        while event collect event))

(defun seconds-since (start)
  (/ (- (get-internal-real-time) start) internal-time-units-per-second))
