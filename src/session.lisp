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

(defun check-sdl3-call (value function)
  "VALUE, the result of a raw call of the C function named FUNCTION. SDL3-CALL-ERROR with
SDL's message when VALUE is NIL or a null pointer. Any other value, 0 too, is returned."
  (if (or (null value)
          (and (cffi:pointerp value) (cffi:null-pointer-p value)))
      (call-error function)
      value))

(defun sdl3-open-p ()
  (plusp (cl-stack-sdl3.ffi:sdl-was-init 0)))

;;; Event watches. SDL has one C callback for all of them and a number for each, the token,
;;; that finds the function in a table. SDL calls it with its own lock held, on any thread:
;;; *WATCH-LOCK* is never held around a call into SDL or of a watch, so the two cannot block
;;; each other. A token is never used twice: one that is still in SDL's list after its removal
;;; finds nothing.

(defvar *watch-lock* (bordeaux-threads:make-lock "cl-stack-sdl3 event watches")
  "Guards *WATCHES*, *LAST-TOKEN* and *CALLBACK-FAILURE*.")

(defvar *watches* (make-hash-table)
  "By token, the function of a pointer to an SDL_Event.")

(defvar *last-token* 0)

(defvar *callback-failure* nil
  "The first SDL3-CALLBACK-ERROR that is not signalled yet, or NIL.")

(defvar *in-callback* nil
  "True while SDL calls a Lisp function on this thread: an event watch or a tray's entry.")

(defun keep-callback-failure (type cause)
  "Keep the failure, a condition of TYPE, for the next POLL-EVENT or WAIT-EVENT. Of several
the first is kept and the others are counted."
  (bordeaux-threads:with-lock-held (*watch-lock*)
    (if *callback-failure*
        (incf (callback-error-others *callback-failure*))
        (setf *callback-failure* (make-condition type :cause cause)))))

(defun take-callback-failure ()
  (bordeaux-threads:with-lock-held (*watch-lock*)
    (shiftf *callback-failure* nil)))

(defun signal-callback-failure ()
  "Signal what a function called by SDL failed with since the last time. Called outside SDL."
  (let ((failure (take-callback-failure)))
    (when failure
      (restart-case (error failure)
        (continue ()
          :report "Go on and take the next event.")))))

(defun call-from-c (type function argument)
  "Call FUNCTION with ARGUMENT. Nothing leaves: the frames below are C. A serious condition is
kept as a condition of TYPE, and so is the fact of a non-local exit, which ends here."
  (block call
    (let ((cause nil) (returned nil))
      (unwind-protect
           (let ((*in-callback* t))
             (handler-case (with-sdl3-float-traps (funcall function argument))
               (serious-condition (condition) (setf cause condition)))
             (setf returned t))
        (when (or cause (not returned))
          (keep-callback-failure type cause))
        ;; takes the place of an exit that is under way
        (return-from call nil)))))

(cffi:defcallback event-watch :uint8 ((token :pointer) (event :pointer))
  (let ((function (bordeaux-threads:with-lock-held (*watch-lock*)
                    (gethash (cffi:pointer-address token) *watches*))))
    (when function
      (call-from-c 'sdl3-event-watch-error function event)))
  ;; SDL ignores a watch's answer
  1)

(defun add-watch (function)
  "Have SDL call FUNCTION with the pointer to each SDL_Event it queues. The new token."
  (with-sdl3-float-traps
    (unless (sdl3-open-p)
      (call-error "SDL_AddEventWatch" "SDL is not open"))
    (let ((token (bordeaux-threads:with-lock-held (*watch-lock*)
                   (setf (gethash (incf *last-token*) *watches*) function)
                   *last-token*)))
      (unless (cl-stack-sdl3.ffi:sdl-add-event-watch (cffi:callback event-watch)
                                                     (cffi:make-pointer token))
        (let ((message (cl-stack-sdl3.ffi:sdl-get-error)))
          (bordeaux-threads:with-lock-held (*watch-lock*)
            (remhash token *watches*))
          (call-error "SDL_AddEventWatch" message)))
      token)))

(defun remove-event-watch (token)
  "Remove the event watch that ADD-EVENT-WATCH gave TOKEN for. T when it was there, else NIL:
a second remove does nothing. Any thread may call it, and so may the watch itself. When
it returns on another thread than the watch runs on, the watch has returned too."
  (when (bordeaux-threads:with-lock-held (*watch-lock*)
          (remhash token *watches*))
    (with-sdl3-float-traps
      (cl-stack-sdl3.ffi:sdl-remove-event-watch (cffi:callback event-watch)
                                                (cffi:make-pointer token)))
    t))

(defun remove-every-watch ()
  (mapc #'remove-event-watch
        (bordeaux-threads:with-lock-held (*watch-lock*)
          (loop for token being the hash-keys of *watches* collect token))))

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
  "SDL_Quit. T when it closed SDL, NIL when SDL was not open. The event watches and the trays
that are left are ended first. An error in the function of one that no POLL-EVENT or
WAIT-EVENT has signalled is a warning, after SDL is closed. Such a function cannot call it:
SDL3-CALL-ERROR."
  (when *in-callback*
    (call-error "SDL_Quit" "called from an event watch or a tray entry, inside SDL"))
  (let ((closed (with-sdl3-float-traps
                  (remove-every-watch)
                  (destroy-every-tray)
                  (when (sdl3-open-p)
                    (cl-stack-sdl3.ffi:sdl-quit)
                    t)))
        (failure (take-callback-failure)))
    (when failure
      (warn "SDL was closed before this was signalled: ~A" failure))
    closed))

(defun sdl3-main-thread-p ()
  "T on the thread SDL takes for its main thread: while SDL is open, the one
that opened it. Any thread may ask."
  (with-sdl3-float-traps
    (cl-stack-sdl3.ffi:sdl-is-main-thread)))
