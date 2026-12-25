(in-package #:cl-stack-sdl3)

;;; SDL events as fresh plists. Each call has its own SDL_Event on the foreign
;;; stack, so no buffer is shared between threads. The keys of a plist are the
;;; slot names of the generated struct.

(defun window-event-names ()
  "A vector of keywords, by event type from SDL_EVENT_WINDOW_FIRST on: the names
of the SDL_EVENT_WINDOW_* constants after that prefix."
  (let* ((first cl-stack-sdl3.ffi:+sdl-event-window-first+)
         (last cl-stack-sdl3.ffi:+sdl-event-window-last+)
         (prefix (string '#:+sdl-event-window-))
         (names (make-array (1+ (- last first)) :initial-element nil)))
    (do-external-symbols (symbol '#:cl-stack-sdl3.ffi names)
      (let ((name (symbol-name symbol)))
        (when (and (uiop:string-prefix-p prefix name)
                   (not (member symbol '(cl-stack-sdl3.ffi:+sdl-event-window-first+
                                         cl-stack-sdl3.ffi:+sdl-event-window-last+))))
          (setf (svref names (- (symbol-value symbol) first))
                (intern (subseq name (length prefix) (1- (length name))) '#:keyword)))))))

(defparameter *window-event-names* (window-event-names)
  "The :EVENT keyword of each window event, by its distance from SDL_EVENT_WINDOW_FIRST.")

(defun event-plist (kind event struct &rest slots)
  "(:TYPE KIND) and each of SLOTS with its value in the foreign STRUCT at EVENT."
  (list* :type kind
         (loop for slot in slots
               collect slot
               collect (cffi:foreign-slot-value event struct slot))))

(defun window-event-plist (event type)
  (list* :type :window
         :event (svref *window-event-names* (- type cl-stack-sdl3.ffi:+sdl-event-window-first+))
         (cddr (event-plist :window event '(:struct cl-stack-sdl3.ffi:sdl-window-event)
                            :window-id :data1 :data2))))

(defun key-event-plist (kind event)
  (event-plist kind event '(:struct cl-stack-sdl3.ffi:sdl-keyboard-event)
               :window-id :scancode :key :mod :down :repeat))

(defun button-event-plist (kind event)
  (event-plist kind event '(:struct cl-stack-sdl3.ffi:sdl-mouse-button-event)
               :window-id :button :clicks :down :x :y))

(defun text-event-plist (event)
  "The text is decoded here: SDL frees it at the next event."
  (let ((struct '(:struct cl-stack-sdl3.ffi:sdl-text-input-event)))
    (list :type :text-input
          :window-id (cffi:foreign-slot-value event struct :window-id)
          :text (or (cffi:foreign-string-to-lisp (cffi:foreign-slot-value event struct :text)
                                                 :encoding :utf-8)
                    ""))))

(defun event-value (event)
  "The SDL_Event at EVENT as a fresh plist."
  (let ((type (cffi:foreign-slot-value event '(:union cl-stack-sdl3.ffi:sdl-event) :type)))
    (cond ((= type cl-stack-sdl3.ffi:+sdl-event-quit+)
           (list :type :quit))
          ((<= cl-stack-sdl3.ffi:+sdl-event-user+ type cl-stack-sdl3.ffi:+sdl-event-last+)
           (event-plist :user event '(:struct cl-stack-sdl3.ffi:sdl-user-event) :code :window-id))
          ((<= cl-stack-sdl3.ffi:+sdl-event-window-first+ type cl-stack-sdl3.ffi:+sdl-event-window-last+)
           (window-event-plist event type))
          ((= type cl-stack-sdl3.ffi:+sdl-event-key-down+)
           (key-event-plist :key-down event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-key-up+)
           (key-event-plist :key-up event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-mouse-motion+)
           (event-plist :mouse-motion event '(:struct cl-stack-sdl3.ffi:sdl-mouse-motion-event)
                        :window-id :state :x :y :xrel :yrel))
          ((= type cl-stack-sdl3.ffi:+sdl-event-mouse-button-down+)
           (button-event-plist :mouse-button-down event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-mouse-button-up+)
           (button-event-plist :mouse-button-up event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-mouse-wheel+)
           (event-plist :mouse-wheel event '(:struct cl-stack-sdl3.ffi:sdl-mouse-wheel-event)
                        :window-id :x :y :direction :mouse-x :mouse-y))
          ((= type cl-stack-sdl3.ffi:+sdl-event-text-input+)
           (text-event-plist event))
          (t
           (list :type :unknown :code type)))))

(defun poll-event ()
  "The next event as a plist, or NIL when the queue is empty. Never blocks."
  (with-sdl3-float-traps
    (cffi:with-foreign-object (event '(:union cl-stack-sdl3.ffi:sdl-event))
      (when (cl-stack-sdl3.ffi:sdl-poll-event event)
        (event-value event)))))

(defun wait-event (&optional timeout-ms)
  "The next event as a plist, waiting for one. With TIMEOUT-MS, NIL when none came
in that many milliseconds."
  (check-type timeout-ms (or null (integer 0 #x7FFFFFFF)))
  (with-sdl3-float-traps
    (cffi:with-foreign-object (event '(:union cl-stack-sdl3.ffi:sdl-event))
      (cond ((if timeout-ms
                 (cl-stack-sdl3.ffi:sdl-wait-event-timeout event timeout-ms)
                 (cl-stack-sdl3.ffi:sdl-wait-event event))
             (event-value event))
            (timeout-ms nil)
            (t (call-error "SDL_WaitEvent"))))))

(defun push-user-event (&key (code 0))
  "Queue an SDL_EVENT_USER event with CODE and return T. Any thread may call it: it
wakes a WAIT-EVENT that blocks on the UI thread. SDL3-CALL-ERROR when SDL refuses."
  (check-type code (signed-byte 32))
  (with-sdl3-float-traps
    (cffi:with-foreign-object (event '(:union cl-stack-sdl3.ffi:sdl-event))
      (dotimes (index (cffi:foreign-type-size '(:union cl-stack-sdl3.ffi:sdl-event)))
        (setf (cffi:mem-aref event :uint8 index) 0))
      (let ((struct '(:struct cl-stack-sdl3.ffi:sdl-user-event)))
        (setf (cffi:foreign-slot-value event struct :type) cl-stack-sdl3.ffi:+sdl-event-user+
              (cffi:foreign-slot-value event struct :code) code))
      (or (cl-stack-sdl3.ffi:sdl-push-event event)
          (call-error "SDL_PushEvent")))))
