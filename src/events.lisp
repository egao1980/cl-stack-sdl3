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

(defun pointer-event-plist (kind event struct &rest slots)
  "EVENT-PLIST and :MOD, the modifiers SDL has as held now: the C event carries none."
  (append (apply #'event-plist kind event struct slots)
          (list :mod (cl-stack-sdl3.ffi:sdl-get-mod-state))))

(defun window-event-plist (event type)
  (list* :type :window
         :event (svref *window-event-names* (- type cl-stack-sdl3.ffi:+sdl-event-window-first+))
         (cddr (event-plist :window event '(:struct cl-stack-sdl3.ffi:sdl-window-event)
                            :window-id :data1 :data2))))

(defun keycode-character (keycode)
  "The graphic character KEYCODE stands for, or NIL: a key without one, a control character
such as Enter's, or U+FFFD, SDL's sign for a key that gives several characters."
  (unless (or (< keycode 32)
              (<= 127 keycode 159)
              (<= #xD800 keycode #xDFFF)
              (= keycode #xFFFD)
              (>= keycode char-code-limit)) ; SDL's bits for keys without a character
    (code-char keycode)))

(defun key-character (event)
  "What the keyboard layout gives for the key of the SDL_KeyboardEvent at EVENT with its
modifiers, or NIL. NIL too on another thread than SDL's: SDL_GetKeyFromScancode reads the
layout without a lock."
  (when (cl-stack-sdl3.ffi:sdl-is-main-thread)
    (let ((struct '(:struct cl-stack-sdl3.ffi:sdl-keyboard-event)))
      (keycode-character
       (cl-stack-sdl3.ffi:sdl-get-key-from-scancode (cffi:foreign-slot-value event struct :scancode)
                                                    (cffi:foreign-slot-value event struct :mod)
                                                    nil)))))

(defun key-event-plist (kind event)
  (append (event-plist kind event '(:struct cl-stack-sdl3.ffi:sdl-keyboard-event)
                       :window-id :scancode :key :mod :down :repeat)
          (list :character (key-character event))))

(defun button-event-plist (kind event)
  (pointer-event-plist kind event '(:struct cl-stack-sdl3.ffi:sdl-mouse-button-event)
                       :window-id :button :clicks :down :x :y))

(defun utf-8-text (pointer)
  "The NUL-terminated UTF-8 at POINTER as a string; \"\" for NULL. SDL's own decoder
reads it: octets that are not UTF-8 become U+FFFD and nothing is signalled. (CFFI's
string conversion signals an error, and the event would be lost.)"
  (with-output-to-string (out)
    (unless (cffi:null-pointer-p pointer)
      (cffi:with-foreign-object (place :pointer)
        (setf (cffi:mem-ref place :pointer) pointer)
        (loop for code = (cl-stack-sdl3.ffi:sdl-step-utf8 place (cffi:null-pointer))
              until (zerop code)
              do (write-char (code-char code) out))))))

(defun text-event-plist (event)
  "The text is decoded here: SDL frees it at the next event."
  (let ((struct '(:struct cl-stack-sdl3.ffi:sdl-text-input-event)))
    (list :type :text-input
          :window-id (cffi:foreign-slot-value event struct :window-id)
          :text (utf-8-text (cffi:foreign-slot-value event struct :text)))))

(defun set-number (number)
  "NUMBER, or NIL for the -1 that SDL has for a number that is not set."
  (and (not (minusp number)) number))

(defun editing-event-plist (event)
  "The input method's composition: its :TEXT, and in it the :START and the :LENGTH of the
selected part, or the cursor when :LENGTH is 0; NIL for one SDL does not know. They count
characters (code points): SDL 3.4.22 counts them so on Windows, from the UTF-16 offsets of
the input method (IME_SendEditingText in SDL_windowskeyboard.c). An empty :TEXT says that
the composition is over."
  (let ((struct '(:struct cl-stack-sdl3.ffi:sdl-text-editing-event)))
    (list :type :text-editing
          :window-id (cffi:foreign-slot-value event struct :window-id)
          :text (utf-8-text (cffi:foreign-slot-value event struct :text))
          :start (set-number (cffi:foreign-slot-value event struct :start))
          :length (set-number (cffi:foreign-slot-value event struct :length)))))

(defun candidates-event-plist (event)
  "The input method's list of candidates: their texts, the index of the selected one or NIL,
and whether the list is horizontal. No :CANDIDATES says that the list is closed. SDL 3.4.22
puts the candidate's number and a space before each text on Windows."
  (let* ((struct '(:struct cl-stack-sdl3.ffi:sdl-text-editing-candidates-event))
         (texts (cffi:foreign-slot-value event struct :candidates)))
    (list :type :text-editing-candidates
          :window-id (cffi:foreign-slot-value event struct :window-id)
          :candidates (loop for index below (cffi:foreign-slot-value event struct :num-candidates)
                            collect (utf-8-text (cffi:mem-aref texts :pointer index)))
          :selected (set-number (cffi:foreign-slot-value event struct :selected-candidate))
          :horizontal (cffi:foreign-slot-value event struct :horizontal))))

(defun drop-event-plist (kind event &optional data-key)
  "A step of a drag onto a window: where the pointer is, and with DATA-KEY the text or the
path. It is decoded here: SDL frees it at the next event."
  (let ((struct '(:struct cl-stack-sdl3.ffi:sdl-drop-event)))
    (append (event-plist kind event struct :window-id :x :y)
            (when data-key
              (list data-key (utf-8-text (cffi:foreign-slot-value event struct :data)))))))

(defun system-theme ()
  "The system's theme, :LIGHT or :DARK. NIL when SDL does not know it."
  (let ((theme (cl-stack-sdl3.ffi:sdl-get-system-theme)))
    (cond ((= theme cl-stack-sdl3.ffi:+sdl-system-theme-light+) :light)
          ((= theme cl-stack-sdl3.ffi:+sdl-system-theme-dark+) :dark))))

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
           (pointer-event-plist :mouse-motion event '(:struct cl-stack-sdl3.ffi:sdl-mouse-motion-event)
                                :window-id :state :x :y :xrel :yrel))
          ((= type cl-stack-sdl3.ffi:+sdl-event-mouse-button-down+)
           (button-event-plist :mouse-button-down event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-mouse-button-up+)
           (button-event-plist :mouse-button-up event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-mouse-wheel+)
           (pointer-event-plist :mouse-wheel event '(:struct cl-stack-sdl3.ffi:sdl-mouse-wheel-event)
                                :window-id :x :y :direction :mouse-x :mouse-y))
          ((= type cl-stack-sdl3.ffi:+sdl-event-text-input+)
           (text-event-plist event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-text-editing+)
           (editing-event-plist event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-text-editing-candidates+)
           (candidates-event-plist event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-drop-begin+)
           ;; SDL knows no place yet
           (event-plist :drop-begin event '(:struct cl-stack-sdl3.ffi:sdl-drop-event) :window-id))
          ((= type cl-stack-sdl3.ffi:+sdl-event-drop-position+)
           (drop-event-plist :drop-position event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-drop-file+)
           (drop-event-plist :drop-file event :path))
          ((= type cl-stack-sdl3.ffi:+sdl-event-drop-text+)
           (drop-event-plist :drop-text event :text))
          ((= type cl-stack-sdl3.ffi:+sdl-event-drop-complete+)
           (drop-event-plist :drop-complete event))
          ((= type cl-stack-sdl3.ffi:+sdl-event-system-theme-changed+)
           ;; the C event does not say which theme it is now
           (list :type :system-theme-changed :theme (system-theme)))
          (t
           (list :type :unknown :code type)))))

(defun take-queued-event (event)
  "Move the oldest queued event to the SDL_Event at EVENT, without pumping; false
when the queue is empty. SDL_PollEvent is false at the poll sentinel too, the mark
SDL puts behind the events of one pump, although events may wait behind it."
  (plusp (cl-stack-sdl3.ffi:sdl-peep-events event 1 cl-stack-sdl3.ffi:+sdl-getevent+
                                            cl-stack-sdl3.ffi:+sdl-event-first+
                                            cl-stack-sdl3.ffi:+sdl-event-last+)))

(defun poll-event ()
  "The next event as a plist, or NIL when the queue is empty. Never blocks. When an event
watch failed since the last call, SDL3-EVENT-WATCH-ERROR, and no event is taken."
  (signal-callback-failure)
  (with-sdl3-float-traps
    (cffi:with-foreign-object (event '(:union cl-stack-sdl3.ffi:sdl-event))
      (when (or (cl-stack-sdl3.ffi:sdl-poll-event event)
                (take-queued-event event))
        (event-value event)))))

(defun wait-event (&optional timeout-ms)
  "The next event as a plist, waiting for one. With TIMEOUT-MS, NIL when none came
in that many milliseconds. TIMEOUT-MS is a non-negative integer. When an event watch failed
since the last call, SDL3-EVENT-WATCH-ERROR, before the wait."
  (check-type timeout-ms (or null (integer 0 #x7FFFFFFF)))
  (signal-callback-failure)
  (with-sdl3-float-traps
    (cffi:with-foreign-object (event '(:union cl-stack-sdl3.ffi:sdl-event))
      (cond ((if timeout-ms
                 (or (cl-stack-sdl3.ffi:sdl-wait-event-timeout event timeout-ms)
                     (take-queued-event event))
                 (cl-stack-sdl3.ffi:sdl-wait-event event))
             (event-value event))
            (timeout-ms nil)
            (t (call-error "SDL_WaitEvent"))))))

(defun add-event-watch (function)
  "Have FUNCTION called with each event, the plist POLL-EVENT gives, when SDL queues it: on
the thread that queues it, inside SDL's call, float traps masked. Returns a token for
REMOVE-EVENT-WATCH. An error or a non-local exit ends the call of FUNCTION and nothing more:
the next POLL-EVENT or WAIT-EVENT signals it as an SDL3-EVENT-WATCH-ERROR. The watch stays."
  (check-type function function)
  (add-watch (lambda (event) (funcall function (event-value event)))))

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
      ;; SDL_PushEvent can fail and set no message: an older one must not pass for its own
      (cl-stack-sdl3.ffi:sdl-clear-error)
      (or (cl-stack-sdl3.ffi:sdl-push-event event)
          (call-error "SDL_PushEvent")))))
