(in-package #:cl-stack-sdl3)

;;; The version check, the float traps and the SDL session. Whether SDL is open
;;; is what SDL itself says (SDL_WasInit): this file keeps no copy of it.

(defun call-with-sdl3-float-traps (thunk)
  "Call THUNK with the float traps :invalid, :divide-by-zero, :overflow and
:inexact masked, and return its values. SDL and the GL drivers compute with them."
  (float-features:with-float-traps-masked (:invalid :divide-by-zero :overflow :inexact)
    (funcall thunk)))

(defmacro with-sdl3-float-traps (&body body)
  "Run BODY as CALL-WITH-SDL3-FLOAT-TRAPS does."
  `(call-with-sdl3-float-traps (lambda () ,@body)))

(defun library-version ()
  "SDL_GetVersion of the loaded library as \"MAJOR.MINOR.MICRO\"."
  (multiple-value-bind (major rest) (floor (cl-stack-sdl3.ffi:sdl-get-version) 1000000)
    (multiple-value-bind (minor micro) (floor rest 1000)
      (format nil "~D.~D.~D" major minor micro))))

(defun check-sdl3-version (&optional (expected (cl-stack-sdl3.ffi:sdl3-header-version)))
  "The loaded library's version when it equals EXPECTED (default: the version of
the headers the bindings were generated from). Else SDL3-VERSION-MISMATCH, with
the restart CONTINUE (return the library's version)."
  (let ((actual (library-version)))
    (if (string= expected actual)
        actual
        (restart-case
            (error 'sdl3-version-mismatch :expected expected :actual actual)
          (continue ()
            :report "Use the loaded SDL3 library."
            actual)))))

;; At ASDF load. After CONTINUE from SDL3-LIBRARY-NOT-FOUND there is no library
;; to ask.
(when (sdl3-library-path)
  (check-sdl3-version))

(defparameter *subsystems*
  `((:audio . ,cl-stack-sdl3.ffi:+sdl-init-audio+)
    (:video . ,cl-stack-sdl3.ffi:+sdl-init-video+)
    (:joystick . ,cl-stack-sdl3.ffi:+sdl-init-joystick+)
    (:haptic . ,cl-stack-sdl3.ffi:+sdl-init-haptic+)
    (:gamepad . ,cl-stack-sdl3.ffi:+sdl-init-gamepad+)
    (:events . ,cl-stack-sdl3.ffi:+sdl-init-events+)
    (:sensor . ,cl-stack-sdl3.ffi:+sdl-init-sensor+)
    (:camera . ,cl-stack-sdl3.ffi:+sdl-init-camera+))
  "The subsystem names OPEN-SDL3 takes and the SDL_INIT_* flag of each.")

(defun subsystem-flags (subsystems)
  "The SDL_INIT_* flags of SUBSYSTEMS. Another name, or none at all, is a
TYPE-ERROR: SDL_Init of nothing succeeds and leaves SDL closed."
  (check-type subsystems cons "a non-empty list of SDL subsystem names")
  (reduce #'logior subsystems
          :key (lambda (name)
                 (or (cdr (assoc name *subsystems*))
                     (error 'type-error :datum name
                                        :expected-type `(member ,@(mapcar #'car *subsystems*)))))))

(defun call-error (function &optional (message (cl-stack-sdl3.ffi:sdl-get-error)))
  "Signal that the C function named FUNCTION failed. Call it right after the call,
or with the MESSAGE taken then. Some failures set no message: the condition says so."
  (error 'sdl3-call-error :function function
                          :message (if (plusp (length message))
                                       message
                                       "no message from SDL")))

(defun sdl3-open-p ()
  (plusp (cl-stack-sdl3.ffi:sdl-was-init 0)))

(defun open-sdl3 (&key (subsystems '(:video :events)))
  "SDL_Init of SUBSYSTEMS, on the thread that is to own SDL. T when it opened SDL,
NIL when SDL was open already: then nothing changes. SDL3-CALL-ERROR when SDL
cannot initialise, and SDL is closed then."
  (let ((flags (subsystem-flags subsystems)))
    (with-sdl3-float-traps
      (cond ((sdl3-open-p) nil)
            ((cl-stack-sdl3.ffi:sdl-init flags) t)
            (t (let ((message (cl-stack-sdl3.ffi:sdl-get-error)))
                 ;; closed before the signal, so a handler already finds it so
                 (cl-stack-sdl3.ffi:sdl-quit)
                 (call-error "SDL_Init" message)))))))

(defun close-sdl3 ()
  "SDL_Quit. T when it closed SDL, NIL when SDL was not open."
  (with-sdl3-float-traps
    (when (sdl3-open-p)
      (cl-stack-sdl3.ffi:sdl-quit)
      t)))

(defun sdl3-main-thread-p ()
  "T on the thread SDL takes for its main thread: while SDL is open, the one
that opened it. Any thread may ask."
  (with-sdl3-float-traps
    (cl-stack-sdl3.ffi:sdl-is-main-thread)))
