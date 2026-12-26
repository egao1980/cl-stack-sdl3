(in-package #:cl-stack-sdl3)

;;; Text input with an input method: on and off for a window, its type, and where the text is.
;;; The events it gives are in events.lisp.

(defparameter *text-input-types*
  `((:text . ,cl-stack-sdl3.ffi:+sdl-textinput-type-text+)
    (:name . ,cl-stack-sdl3.ffi:+sdl-textinput-type-text-name+)
    (:email . ,cl-stack-sdl3.ffi:+sdl-textinput-type-text-email+)
    (:username . ,cl-stack-sdl3.ffi:+sdl-textinput-type-text-username+)
    (:password . ,cl-stack-sdl3.ffi:+sdl-textinput-type-text-password-hidden+)
    (:password-visible . ,cl-stack-sdl3.ffi:+sdl-textinput-type-text-password-visible+)
    (:number . ,cl-stack-sdl3.ffi:+sdl-textinput-type-number+)
    (:number-password . ,cl-stack-sdl3.ffi:+sdl-textinput-type-number-password-hidden+)
    (:number-password-visible . ,cl-stack-sdl3.ffi:+sdl-textinput-type-number-password-visible+))
  "The types START-TEXT-INPUT takes and the SDL_TextInputType of each.")

;;; SDL 3.4.22 ignores the type on Windows: WIN_StartTextInput does not read its properties.
;;; The text services take it as the input scope of the window, from SetInputScope of msctf.dll.

#+windows
(cffi:load-foreign-library
 ;; by absolute path, as the SDL library: never through the search path
 (merge-pathnames "System32/msctf.dll" (uiop:getenv-absolute-directory "SystemRoot")))

#+windows
(cffi:defcfun ("SetInputScope" set-input-scope) :int32 ; HRESULT
  (window :pointer)
  (scope :int))

#+windows
(defun input-scope (type)
  "The InputScope of the text input TYPE. The numbers are those of InputScope.h in the
Windows SDK 10.0.26100.0: IS_DEFAULT, IS_NUMBER and IS_PASSWORD."
  (ecase type
    ((:text :name :email :username) 0)
    (:number 29)
    ((:password :password-visible :number-password :number-password-visible) 31)))

(defun tell-text-services (window type)
  "Give WINDOW the input scope of TYPE on Windows; elsewhere nothing. Nothing too for a
window with no HWND: that of another video driver, or no window."
  #-windows (declare (ignore window type))
  #+windows
  (let ((handle (cl-stack-sdl3.ffi:sdl-get-pointer-property
                 (cl-stack-sdl3.ffi:sdl-get-window-properties window)
                 "SDL.window.win32.hwnd" ; SDL_PROP_WINDOW_WIN32_HWND_POINTER
                 (cffi:null-pointer))))
    (unless (cffi:null-pointer-p handle)
      (let ((result (set-input-scope handle (input-scope type))))
        (when (minusp result)
          (call-error "SetInputScope" (format nil "HRESULT 0x~8,'0X" (ldb (byte 32 0) result))))))))

(defun start-text-input (window &key (type :text) multiline)
  "Turn text input on for WINDOW and return T: text and the input method's composition come
as :TEXT-INPUT and :TEXT-EDITING events while the window has the keyboard focus. TYPE says
what the text is: :TEXT, :NAME, :EMAIL, :USERNAME, :PASSWORD, :PASSWORD-VISIBLE, :NUMBER,
:NUMBER-PASSWORD or :NUMBER-PASSWORD-VISIBLE; another is a TYPE-ERROR. MULTILINE is true for
a text of several lines. When text input is on already, the new TYPE and MULTILINE replace
the old. On Windows the text services get TYPE as the input scope of the window (a password,
a number or the default); what an input method does with it is its own affair. Call
STOP-TEXT-INPUT before the window is destroyed. SDL3-CALL-ERROR when SDL or Windows refuses;
text input is not turned on then. On SDL's thread only."
  (let ((number (or (cdr (assoc type *text-input-types*))
                    (error 'type-error :datum type
                                       :expected-type `(member ,@(mapcar #'car *text-input-types*))))))
    (with-sdl3-float-traps
      ;; First, so that a password never goes to a service that was not told. And at each call:
      ;; when text input is on already, SDL only stores the new properties.
      (tell-text-services window type)
      (let ((properties (cl-stack-sdl3.ffi:sdl-create-properties)))
        (when (zerop properties)
          (call-error "SDL_CreateProperties"))
        (unwind-protect
             (progn
               (check-sdl3-call (cl-stack-sdl3.ffi:sdl-set-number-property
                                 properties "SDL.textinput.type" number) ; SDL_PROP_TEXTINPUT_TYPE_NUMBER
                                "SDL_SetNumberProperty")
               (check-sdl3-call (cl-stack-sdl3.ffi:sdl-set-boolean-property
                                 properties "SDL.textinput.multiline" ; SDL_PROP_TEXTINPUT_MULTILINE_BOOLEAN
                                 (and multiline t))
                                "SDL_SetBooleanProperty")
               ;; SDL copies the set
               (check-sdl3-call (cl-stack-sdl3.ffi:sdl-start-text-input-with-properties window properties)
                                "SDL_StartTextInputWithProperties"))
          (cl-stack-sdl3.ffi:sdl-destroy-properties properties))))))

(defun stop-text-input (window)
  "Turn text input off for WINDOW and return T, also when it was off. A composition is
cancelled. On Windows the window's input scope is the default again: Windows asks for that
before a window is destroyed. SDL3-CALL-ERROR when SDL or Windows refuses. On SDL's thread only."
  (with-sdl3-float-traps
    (check-sdl3-call (cl-stack-sdl3.ffi:sdl-stop-text-input window) "SDL_StopTextInput")
    (tell-text-services window :text)
    t))

(defun text-input-active-p (window)
  "T when text input is on for WINDOW, else NIL. SDL3-CALL-ERROR when it is no window. On
SDL's thread only."
  (with-sdl3-float-traps
    ;; false is an answer and a failure: only the failure sets a message
    (cl-stack-sdl3.ffi:sdl-clear-error)
    (or (cl-stack-sdl3.ffi:sdl-text-input-active window)
        (let ((message (cl-stack-sdl3.ffi:sdl-get-error)))
          (when (plusp (length message))
            (call-error "SDL_TextInputActive" message))))))

(defun clear-composition (window)
  "Cancel the input method's composition in WINDOW, without its text, and return T. Text input
stays on. SDL3-CALL-ERROR when SDL refuses. On SDL's thread only."
  (with-sdl3-float-traps
    (check-sdl3-call (cl-stack-sdl3.ffi:sdl-clear-composition window) "SDL_ClearComposition")))

(defun set-text-input-area (window x y width height &key (cursor 0))
  "Tell the input method where the text is, so that its windows open beside it, and return T.
The area is in WINDOW's coordinates; CURSOR is the cursor's distance from X. All are integers
of 32 bits. SDL3-CALL-ERROR when SDL refuses. On SDL's thread only."
  (dolist (number (list x y width height cursor))
    (check-type number (signed-byte 32)))
  (with-sdl3-float-traps
    (let ((struct '(:struct cl-stack-sdl3.ffi:sdl-rect)))
      (cffi:with-foreign-object (area struct)
        (loop for slot in '(:x :y :w :h)
              for number in (list x y width height)
              do (setf (cffi:foreign-slot-value area struct slot) number))
        (check-sdl3-call (cl-stack-sdl3.ffi:sdl-set-text-input-area window area cursor)
                         "SDL_SetTextInputArea")))))

(defun text-input-area (window)
  "What SET-TEXT-INPUT-AREA gave WINDOW, as five values: x, y, width, height and cursor. All
are 0 before. SDL3-CALL-ERROR when SDL refuses. On SDL's thread only."
  (with-sdl3-float-traps
    (let ((struct '(:struct cl-stack-sdl3.ffi:sdl-rect)))
      (cffi:with-foreign-objects ((area struct) (cursor :int))
        (check-sdl3-call (cl-stack-sdl3.ffi:sdl-get-text-input-area window area cursor)
                         "SDL_GetTextInputArea")
        (values (cffi:foreign-slot-value area struct :x)
                (cffi:foreign-slot-value area struct :y)
                (cffi:foreign-slot-value area struct :w)
                (cffi:foreign-slot-value area struct :h)
                (cffi:mem-ref cursor :int))))))
