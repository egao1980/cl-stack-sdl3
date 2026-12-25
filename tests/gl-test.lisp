(in-package #:cl-stack-sdl3/tests)

;;; A window and an OpenGL ES context, through the generated functions. The
;;; window is hidden and never shown. It needs a display and a driver with an
;;; OpenGL ES profile: without them the test fails, it is never skipped. All
;;; SDL and GL calls are made on the thread that runs the test, float traps
;;; masked.

(defun gl-string (name)
  "glGetString(NAME) of the current context, resolved through SDL."
  (let ((address (ffi:sdl-gl-get-proc-address "glGetString")))
    (and (not (cffi:null-pointer-p address))
         (cffi:foreign-funcall-pointer address () :unsigned-int name :string))))

(deftest hidden-window-with-an-opengl-es-context
  (call-in-sdl3
   '(:video :events)
   (lambda ()
     (ffi:sdl-gl-reset-attributes)
     (ok (ffi:sdl-gl-set-attribute ffi:+sdl-gl-context-profile-mask+ ffi:+sdl-gl-context-profile-es+)
         "ask for the ES profile")
     (ok (ffi:sdl-gl-set-attribute ffi:+sdl-gl-context-major-version+ 3))
     (ok (ffi:sdl-gl-set-attribute ffi:+sdl-gl-context-minor-version+ 0))
     (let ((window (ffi:sdl-create-window "cl-stack-sdl3 test" 320 240
                                          (logior ffi:+sdl-window-hidden+ ffi:+sdl-window-opengl+))))
       (ok (and (cffi:pointerp window) (not (cffi:null-pointer-p window)))
           (format nil "SDL_CreateWindow gave a window~@[: ~A~]"
                   (and (cffi:null-pointer-p window) (ffi:sdl-get-error))))
       (unless (cffi:null-pointer-p window)
         (unwind-protect
              (let ((flags (ffi:sdl-get-window-flags window))
                    (id (ffi:sdl-get-window-id window)))
                (ok (logtest ffi:+sdl-window-hidden+ flags) "the window is hidden")
                (ok (logtest ffi:+sdl-window-opengl+ flags) "and usable with OpenGL")
                (ok (plusp id) "it has a window id")
                (ok (cffi:pointer-eq window (ffi:sdl-get-window-from-id id)))
                (ok (equal "cl-stack-sdl3 test" (ffi:sdl-get-window-title window))
                    "a const char * result is a Lisp string")
                (cffi:with-foreign-objects ((width :int) (height :int))
                  (ok (ffi:sdl-get-window-size window width height))
                  (ok (equal '(320 240) (list (cffi:mem-ref width :int) (cffi:mem-ref height :int)))))
                (let ((context (ffi:sdl-gl-create-context window)))
                  (ok (and (cffi:pointerp context) (not (cffi:null-pointer-p context)))
                      (format nil "SDL_GL_CreateContext gave a context~@[: ~A~]"
                              (and (cffi:null-pointer-p context) (ffi:sdl-get-error))))
                  (unless (cffi:null-pointer-p context)
                    (ok (eq t (ffi:sdl-gl-make-current window context)) "the context is made current")
                    (ok (cffi:pointer-eq context (ffi:sdl-gl-get-current-context)))
                    (ok (cffi:pointer-eq window (ffi:sdl-gl-get-current-window)))
                    (let ((version (gl-string +gl-version+)))
                      (ok (stringp version) "glGetString resolves through sdl-gl-get-proc-address")
                      (ok (and (stringp version) (search "OpenGL ES" version))
                          (format nil "GL_VERSION names OpenGL ES: ~S" version))
                      (ok (and (stringp version)
                               (let ((digit (position-if #'digit-char-p version)))
                                 (and digit (>= (digit-char-p (char version digit)) 3))))
                          "version 3 or later"))
                    (cffi:with-foreign-object (value :int)
                      (ok (ffi:sdl-gl-get-attribute ffi:+sdl-gl-context-profile-mask+ value))
                      (ok (eql ffi:+sdl-gl-context-profile-es+ (cffi:mem-ref value :int))
                          "the context has the ES profile"))
                    (ok (eq t (ffi:sdl-clear-error)))
                    (ok (eq t (ffi:sdl-gl-destroy-context context)) "the context is destroyed"))))
           (ffi:sdl-destroy-window window))
         (ok (equal "" (ffi:sdl-get-error)) "destroying the context and the window left no error")
         (ok (member :destroyed
                     (mapcar (lambda (event) (getf event :event))
                             (remove :window (drain-events) :key (lambda (event) (getf event :type))
                                                             :test-not #'eq)))
             "the window's events are in the queue: it was destroyed"))))))
