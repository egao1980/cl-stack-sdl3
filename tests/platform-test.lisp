(in-package #:cl-stack-sdl3/tests)

;;; What differs from platform to platform: the native handle of a window, the Metal view,
;;; the thread that may open SDL. And the events of drag and drop, pushed into SDL's queue
;;; by hand.

;;; ---- the native handle ----

(defun live-pointer-p (value)
  (and (cffi:pointerp value) (not (cffi:null-pointer-p value))))

(deftest the-native-handle-of-a-window
  (with-hidden-window (window)
    (let* ((driver (video-driver))
           (handle (sdl3:window-native-handle window)))
      (testing (format nil "driver ~A" driver)
        (ok (eq :kind (first handle)) "a plist that starts with :kind")
        (ok (eq (cdr (assoc driver '(("windows" . :win32) ("cocoa" . :cocoa)
                                     ("x11" . :x11) ("wayland" . :wayland))
                            :test #'equal))
                (getf handle :kind))
            (format nil "the kind is ~S" (getf handle :kind)))
        (if (eq :x11 (getf handle :kind))
            (ok (typep (getf handle :window) '(integer 1)) "an X11 window is a number")
            (ok (live-pointer-p (getf handle :window)) "the window is a pointer"))
        (if (member (getf handle :kind) '(:x11 :wayland))
            (ok (live-pointer-p (getf handle :display)) "with the connection it belongs to")
            (ok (eq :none (getf handle :display :none)) "with no display: there is none"))))))

#+windows
(deftest the-handle-is-the-window-of-windows
  (cffi:load-foreign-library
   ;; SBCL has it open from the start, Miser does not
   (merge-pathnames "System32/user32.dll" (uiop:getenv-absolute-directory "SystemRoot")))
  (with-hidden-window (window)
    (let ((hwnd (getf (sdl3:window-native-handle window) :window)))
      (ok (/= 0 (cffi:foreign-funcall "IsWindow" :pointer hwnd :int)) "user32 knows it"))))

(deftest a-driver-without-a-native-handle
  (sdl3:call-with-sdl3-float-traps
   (lambda ()
     ;; above a driver named in the environment
     (ok (ffi:sdl-set-hint-with-priority "SDL_VIDEO_DRIVER" "dummy" ffi:+sdl-hint-override+))
     (with-hidden-window (window)
       (ok (equal "dummy" (video-driver)))
       (ok (null (sdl3:window-native-handle window)))))))

(deftest the-native-handle-of-no-window
  (with-sdl3 (:video :events)
    (let ((seen (condition-of sdl3:sdl3-call-error
                  (sdl3:window-native-handle (cffi:null-pointer)))))
      (ok seen)
      (ok (equal "SDL_GetWindowProperties" (and seen (sdl3:sdl3-call-error-function seen)))))))

;;; ---- the Metal view ----

(deftest a-metal-view
  (with-hidden-window (window)
    (if (uiop:os-macosx-p)
        (let ((view (sdl3:create-metal-view window)))
          (ok (live-pointer-p view) "a view")
          (ok (live-pointer-p (sdl3:metal-view-layer view)) "its CAMetalLayer")
          (ok (cffi:pointer-eq (sdl3:metal-view-layer view) (sdl3:metal-view-layer view)))
          (ok (eq t (sdl3:destroy-metal-view view)))
          (let ((again (sdl3:create-metal-view window)))
            (ok (live-pointer-p again) "another one after it")
            (sdl3:destroy-metal-view again)))
        (let ((seen (condition-of sdl3:sdl3-call-error (sdl3:create-metal-view window))))
          (ok seen "Metal is macOS' only")
          (ok (equal "SDL_Metal_CreateView" (and seen (sdl3:sdl3-call-error-function seen))))))))

(deftest the-layer-of-no-view
  (with-sdl3 (:video :events)
    (let ((seen (condition-of sdl3:sdl3-call-error (sdl3:metal-view-layer (cffi:null-pointer)))))
      (ok (equal "SDL_Metal_GetLayer" (and seen (sdl3:sdl3-call-error-function seen)))))))

;;; ---- the thread ----

(defun intersect-p (some others)
  (and (intersection some others) t))

(deftest what-a-hidden-window-gets
  (with-hidden-window (window)
    (ffi:sdl-set-window-size window 320 200)
    (ffi:sdl-sync-window window)
    (let ((events (loop for event = (sdl3:poll-event)
                        while event
                        when (eq :window (getf event :type))
                          collect (getf event :event)))
          (flags (ffi:sdl-get-window-flags window))
          (density (sdl3:window-pixel-density window))
          (scale (sdl3:window-display-scale window)))
      (ok (logtest ffi:+sdl-window-hidden+ flags)
          (format nil "~A: density ~A, scale ~A, events ~S" (video-driver) density scale events))
      (ok (not (logtest ffi:+sdl-window-input-focus+ flags)) "no focus, so no text")
      (ok (not (intersect-p events '(:shown :focus-gained :exposed)))
          "it is not shown, and nothing asks to draw it")
      (ok (member :resized events) "it is told its new size")
      (ok (equal (list (* 320 density) (* 200 density))
                 (multiple-value-list (sdl3:window-size-in-pixels window)))
          "and its size in pixels is that times the density"))))

(deftest video-on-another-thread
  ;; A thread of its own opens SDL, uses it and closes it.
  (let ((answer (bordeaux-threads:join-thread
                 (bordeaux-threads:make-thread
                  (lambda ()
                    (handler-case
                        (with-sdl3 (:video :events)
                          (list :opened (sdl3:sdl3-main-thread-p)))
                      (sdl3:sdl3-call-error (condition)
                        (list :refused (sdl3:sdl3-call-error-message condition)))))))))
    (if (uiop:os-macosx-p)
        (ok (eq :refused (first answer))
            (format nil "macOS: only the first thread of the process may: ~S" (second answer)))
        (ok (equal '(:opened t) answer) "SDL belongs to the thread that opens it"))
    (ok (null (sdl3:close-sdl3)) "nothing is left open")))

;;; ---- drag and drop ----

(defun push-drop (type &rest names-and-values)
  (apply #'push-event '(:struct ffi:sdl-drop-event) :type type names-and-values))

(deftest the-events-of-a-drop
  (with-sdl3 (:events)
    (drain-events)
    (let ((path "/tmp/héllo ✓.txt"))
      (cffi:with-foreign-strings ((file path :encoding :utf-8) (text "два" :encoding :utf-8))
        (push-drop ffi:+sdl-event-drop-begin+ :window-id 7)
        (push-drop ffi:+sdl-event-drop-position+ :window-id 7 :x 10.5 :y 20.0)
        (push-drop ffi:+sdl-event-drop-file+ :window-id 7 :x 10.5 :y 20.0 :data file)
        (push-drop ffi:+sdl-event-drop-text+ :window-id 7 :x 10.5 :y 20.0 :data text)
        (push-drop ffi:+sdl-event-drop-complete+ :window-id 7 :x 10.5 :y 20.0)
        (let ((events (drain-events)))
          ;; a plist keeps nothing of SDL's memory
          (setf (cffi:mem-ref file :uint8) 0
                (cffi:mem-ref text :uint8) 0)
          (ok (equal `((:type :drop-begin :window-id 7)
                       (:type :drop-position :window-id 7 :x 10.5 :y 20.0)
                       (:type :drop-file :window-id 7 :x 10.5 :y 20.0 :path ,path)
                       (:type :drop-text :window-id 7 :x 10.5 :y 20.0 :text "два")
                       (:type :drop-complete :window-id 7 :x 10.5 :y 20.0))
                     events)))))))

(deftest a-drop-without-data
  (with-sdl3 (:events)
    (drain-events)
    (push-drop ffi:+sdl-event-drop-file+)
    (push-drop ffi:+sdl-event-drop-text+)
    (ok (equal '((:type :drop-file :window-id 0 :x 0.0 :y 0.0 :path "")
                 (:type :drop-text :window-id 0 :x 0.0 :y 0.0 :text ""))
               (drain-events))
        "on no window, and NULL reads as the empty string")))
