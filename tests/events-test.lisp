(in-package #:cl-stack-sdl3/tests)

;;; SDL itself, with no window: the session, the main-thread predicate, and
;;; events written through the generated structs and read back as Lisp values.
;;; Each test opens SDL with the events subsystem only and closes it again,
;;; and makes its SDL calls on the thread that runs the test. They are never
;;; skipped.

(defun events-only-p ()
  "True when SDL has the events subsystem and not the video subsystem."
  (let ((open (ffi:sdl-was-init 0)))
    (and (logtest ffi:+sdl-init-events+ open)
         (not (logtest ffi:+sdl-init-video+ open)))))

(deftest open-and-close
  (sdl3:call-with-sdl3-float-traps
   (lambda ()
     (ok (zerop (ffi:sdl-was-init 0)) "SDL is closed before the test")
     (ok (null (sdl3:close-sdl3)) "close-sdl3 returns NIL when SDL was not open")
     (unwind-protect
          (progn
            (ok (eq t (sdl3:open-sdl3)) "open-sdl3 returns T when it opened SDL")
            (let ((open (ffi:sdl-was-init 0)))
              (ok (logtest ffi:+sdl-init-video+ open) "the default subsystems: video")
              (ok (logtest ffi:+sdl-init-events+ open) "and events")
              (ok (not (logtest ffi:+sdl-init-audio+ open)) "and nothing nobody asked for"))
            (ok (null (sdl3:open-sdl3)) "and NIL when SDL was open already")
            (ok (logtest ffi:+sdl-init-video+ (ffi:sdl-was-init 0))))
       (ok (eq t (sdl3:close-sdl3)) "close-sdl3 returns T when it closed SDL"))
     (ok (zerop (ffi:sdl-was-init 0)) "no subsystem is left open")
     (ok (null (sdl3:close-sdl3)) "and NIL the second time")
     (unwind-protect
          (progn
            (ok (eq t (sdl3:open-sdl3 :subsystems '(:events))) "SDL opens again after a close")
            (ok (events-only-p) ":subsystems names what is opened")
            (ok (null (sdl3:open-sdl3 :subsystems '(:video :events)))
                "open-sdl3 on an open SDL returns NIL")
            (ok (events-only-p) "and changes nothing, whatever it was asked for"))
       (ok (eq t (sdl3:close-sdl3))))
     (ok (zerop (ffi:sdl-was-init 0))))))

(deftest open-failure-carries-sdl-s-message
  (sdl3:call-with-sdl3-float-traps
   (lambda ()
     (ok (zerop (ffi:sdl-was-init 0)) "SDL is closed before the test")
     ;; SDL_HINT_VIDEO_DRIVER: a driver SDL does not have, so SDL_Init fails.
     (ok (ffi:sdl-set-hint-with-priority "SDL_VIDEO_DRIVER" "no-such-driver" ffi:+sdl-hint-override+)
         "above a driver named in the environment")
     (unwind-protect
          (let ((seen nil) (result :unset))
            (setf result (handler-case (sdl3:open-sdl3)
                           (sdl3:sdl3-call-error (condition)
                             (setf seen condition)
                             :failed)))
            (ok (eq :failed result) "open-sdl3 signals sdl3-call-error when SDL cannot initialise")
            (ok (typep seen 'sdl3:sdl3-error))
            (ok (typep seen 'error))
            (when seen
              (ok (equal "SDL_Init" (sdl3:sdl3-call-error-function seen))
                  "the condition names the C function that failed")
              (ok (equal "no-such-driver not available" (sdl3:sdl3-call-error-message seen))
                  "and carries SDL_GetError's text")
              (ok (search "SDL_Init" (princ-to-string seen)) "the report names the function")
              (ok (search "no-such-driver not available" (princ-to-string seen))
                  "the report gives SDL's message"))
            (ok (zerop (ffi:sdl-was-init 0)) "a failed open leaves no subsystem open")
            (ok (null (sdl3:close-sdl3)) "and SDL counts as closed"))
       (ffi:sdl-reset-hint "SDL_VIDEO_DRIVER")
       (sdl3:close-sdl3))
     (unwind-protect
          (ok (eq t (sdl3:open-sdl3)) "SDL opens once the hint is gone")
       (ok (eq t (sdl3:close-sdl3))))
     (ok (signals (sdl3:open-sdl3 :subsystems '(:no-such-subsystem)) 'error)
         "an unknown subsystem name is an error")
     (ok (null (sdl3:close-sdl3)) "and opens nothing"))))

(cffi:defcallback drop-every-event :uint8 ((userdata :pointer) (event :pointer))
  (declare (ignore userdata event))
  0)

(deftest a-call-that-fails-without-a-message-says-so
  (flet ((push-error ()
           (handler-case (progn (sdl3:push-user-event :code 1) nil)
             (sdl3:sdl3-call-error (condition) condition))))
    (testing "SDL is closed: SDL_PushEvent fails and sets no error"
      (ffi:sdl-clear-error)
      (let ((seen (push-error)))
        (ok seen)
        (ok (equal "SDL_PushEvent" (sdl3:sdl3-call-error-function seen)))
        (ok (plusp (length (sdl3:sdl3-call-error-message seen))) "the message is not empty")
        (ok (search "no message from SDL" (princ-to-string seen)) "the report says it"))
      (ok (cffi:null-pointer-p (ffi:sdl-get-window-from-id 4242)))
      (let ((stale (ffi:sdl-get-error)))
        (ok (plusp (length stale)) "an earlier call left a message")
        (let ((seen (push-error)))
          (ok seen)
          (ok (not (search stale (princ-to-string seen))) "it is not reported")
          (ok (search "no message from SDL" (princ-to-string seen))))))
    (testing "an event filter drops the event: an older message is not taken for this failure"
      (call-in-sdl3
       '(:events)
       (lambda ()
         (ffi:sdl-set-event-filter (cffi:callback drop-every-event) (cffi:null-pointer))
         (unwind-protect
              (progn
                (ok (cffi:null-pointer-p (ffi:sdl-get-window-from-id 4242)))
                (let ((stale (ffi:sdl-get-error)))
                  (ok (plusp (length stale)) "an earlier call left a message")
                  (let ((seen (push-error)))
                    (ok seen)
                    (ok (not (search stale (princ-to-string seen))) "it is not reported")
                    (ok (search "no message from SDL" (princ-to-string seen))))))
           (ffi:sdl-set-event-filter (cffi:null-pointer) (cffi:null-pointer))))))))

(deftest main-thread-predicate
  (call-in-sdl3
   '(:events)
   (lambda ()
     (ok (eq t (sdl3:sdl3-main-thread-p)) "T on the thread that opened SDL")
     (let* ((opener (bordeaux-threads:current-thread))
            (answer (bordeaux-threads:join-thread
                     (bordeaux-threads:make-thread
                      (lambda ()
                        (list (sdl3:sdl3-main-thread-p)
                              (eq opener (bordeaux-threads:current-thread))))
                      :name "cl-stack-sdl3-test-other"))))
       (ok (equal '(nil nil) answer) "NIL on another thread"))
     (ok (eq t (sdl3:sdl3-main-thread-p)) "still T on the opening thread"))))

;;; SDL reads the events itself (SDL_GetEventDescription), so a member the
;;; generated struct puts at the wrong offset shows up in SDL's own words.
(deftest sdl-reads-what-the-generated-structs-write
  (call-in-sdl3
   '(:events)
   (lambda ()
     (ok (equal "SDL_EVENT_QUIT (timestamp=0)"
                (describe-event '(:struct ffi:sdl-quit-event) :type ffi:+sdl-event-quit+)))
     (ok (equal "SDL_EVENT_KEY_DOWN (timestamp=123 windowid=77 which=3 state=pressed repeat=false scancode=4 keycode=97 mod=0x41)"
                (describe-event '(:struct ffi:sdl-keyboard-event)
                                :type ffi:+sdl-event-key-down+ :timestamp 123 :window-id 77 :which 3
                                :scancode ffi:+sdl-scancode-a+ :key ffi:+sdlk-a+
                                :mod (logior ffi:+sdl-kmod-lshift+ ffi:+sdl-kmod-lctrl+)
                                :raw 30 :down t :repeat nil)))
     (ok (equal "SDL_EVENT_KEY_UP (timestamp=0 windowid=78 which=0 state=released repeat=true scancode=5 keycode=98 mod=0x2)"
                (describe-event '(:struct ffi:sdl-keyboard-event)
                                :type ffi:+sdl-event-key-up+ :window-id 78 :scancode 5 :key 98
                                :mod ffi:+sdl-kmod-rshift+ :down nil :repeat t)))
     (ok (equal (format nil "SDL_EVENT_USER+2 (timestamp=0 windowid=9 code=42 data1=~A data2=~A)"
                        ;; C's %p
                        (if (uiop:os-windows-p) "0000000000001234" "0x1234")
                        (if (uiop:os-windows-p) "0000000000005678" "0x5678"))
                (describe-event '(:struct ffi:sdl-user-event)
                                :type (+ ffi:+sdl-event-user+ 2) :window-id 9 :code 42
                                :data1 (cffi:make-pointer #x1234) :data2 (cffi:make-pointer #x5678))))
     (ok (equal "SDL_EVENT_WINDOW_RESIZED (timestamp=0 windowid=5 event=SDL_EVENT_WINDOW_RESIZED data1=640 data2=480)"
                (describe-event '(:struct ffi:sdl-window-event)
                                :type ffi:+sdl-event-window-resized+ :window-id 5 :data1 640 :data2 480)))
     (ok (equal "SDL_EVENT_MOUSE_MOTION (timestamp=0 windowid=5 which=9 state=1 x=10.5 y=20.25 xrel=-1.5 yrel=2)"
                (describe-event '(:struct ffi:sdl-mouse-motion-event)
                                :type ffi:+sdl-event-mouse-motion+ :window-id 5 :which 9 :state 1
                                :x 10.5 :y 20.25 :xrel -1.5 :yrel 2.0)))
     (ok (equal "SDL_EVENT_MOUSE_BUTTON_DOWN (timestamp=0 windowid=6 which=9 button=3 state=pressed clicks=2 x=1.5 y=2.5)"
                (describe-event '(:struct ffi:sdl-mouse-button-event)
                                :type ffi:+sdl-event-mouse-button-down+ :window-id 6 :which 9
                                :button ffi:+sdl-button-right+ :down t :clicks 2 :x 1.5 :y 2.5)))
     (ok (equal "SDL_EVENT_MOUSE_WHEEL (timestamp=0 windowid=7 which=9 x=0.5 y=-1 integer_x=0 integer_y=-1 direction=flipped)"
                (describe-event '(:struct ffi:sdl-mouse-wheel-event)
                                :type ffi:+sdl-event-mouse-wheel+ :window-id 7 :which 9 :x 0.5 :y -1.0
                                :direction ffi:+sdl-mousewheel-flipped+ :mouse-x 3.0 :mouse-y 4.0
                                :integer-x 0 :integer-y -1)))
     (ok (equal "SDL_EVENT_FINGER_DOWN (timestamp=0 touchid=11 fingerid=12 x=0.250000 y=0.500000 dx=0.125000 dy=0.750000 pressure=1.000000)"
                (describe-event '(:struct ffi:sdl-touch-finger-event)
                                :type ffi:+sdl-event-finger-down+ :touch-id 11 :finger-id 12
                                :x 0.25 :y 0.5 :dx 0.125 :dy 0.75 :pressure 1.0 :window-id 13))
         "64-bit ids from a header that is not bound")
     (cffi:with-foreign-string (text "héllo ✓" :encoding :utf-8)
       (ok (equal "SDL_EVENT_TEXT_INPUT (timestamp=0 windowid=8 text='héllo ✓')"
                  (describe-event '(:struct ffi:sdl-text-input-event)
                                  :type ffi:+sdl-event-text-input+ :window-id 8 :text text)))
       (ok (equal "SDL_EVENT_TEXT_EDITING (timestamp=0 windowid=8 text='héllo ✓' start=2 length=3)"
                  (describe-event '(:struct ffi:sdl-text-editing-event)
                                  :type ffi:+sdl-event-text-editing+ :window-id 8 :text text
                                  :start 2 :length 3)))))))

(deftest pushed-events-come-back-as-lisp-values
  (call-in-sdl3
   '(:events)
   (lambda ()
     (ok (events-only-p) "only the events subsystem is open: there is no window")
     (drain-events)
     (ok (null (sdl3:poll-event)) "poll-event returns NIL when the queue is empty")
     (cffi:with-foreign-string (text "héllo ✓" :encoding :utf-8)
       (ok (push-event '(:struct ffi:sdl-user-event)
                       :type ffi:+sdl-event-user+ :window-id 9 :code 42))
       (ok (push-event '(:struct ffi:sdl-keyboard-event)
                       :type ffi:+sdl-event-key-down+ :window-id 77 :which 3
                       :scancode ffi:+sdl-scancode-a+ :key ffi:+sdlk-a+
                       :mod (logior ffi:+sdl-kmod-lshift+ ffi:+sdl-kmod-lctrl+) :down t :repeat nil))
       (ok (push-event '(:struct ffi:sdl-keyboard-event)
                       :type ffi:+sdl-event-key-up+ :window-id 78 :scancode 5 :key 98
                       :mod ffi:+sdl-kmod-rshift+ :down nil :repeat t))
       (ok (push-event '(:struct ffi:sdl-mouse-motion-event)
                       :type ffi:+sdl-event-mouse-motion+ :window-id 5 :state 1
                       :x 10.5 :y 20.25 :xrel -1.5 :yrel 2.0))
       (ok (push-event '(:struct ffi:sdl-mouse-button-event)
                       :type ffi:+sdl-event-mouse-button-down+ :window-id 6
                       :button ffi:+sdl-button-right+ :down t :clicks 2 :x 1.5 :y 2.5))
       (ok (push-event '(:struct ffi:sdl-mouse-button-event)
                       :type ffi:+sdl-event-mouse-button-up+ :window-id 6
                       :button ffi:+sdl-button-left+ :down nil :clicks 1 :x 3.5 :y 4.5))
       (ok (push-event '(:struct ffi:sdl-mouse-wheel-event)
                       :type ffi:+sdl-event-mouse-wheel+ :window-id 7 :x 0.5 :y -1.0
                       :direction ffi:+sdl-mousewheel-flipped+ :mouse-x 3.0 :mouse-y 4.0))
       (ok (push-event '(:struct ffi:sdl-text-input-event)
                       :type ffi:+sdl-event-text-input+ :window-id 8 :text text))
       (ok (push-event '(:struct ffi:sdl-window-event)
                       :type ffi:+sdl-event-window-resized+ :window-id 5 :data1 640 :data2 480))
       (ok (push-event '(:struct ffi:sdl-window-event)
                       :type ffi:+sdl-event-window-close-requested+ :window-id 5))
       (ok (push-event '(:struct ffi:sdl-user-event)
                       :type (+ ffi:+sdl-event-user+ 2) :code -7))
       (ok (push-event '(:struct ffi:sdl-common-event) :type ffi:+sdl-event-clipboard-update+))
       (ok (push-event '(:struct ffi:sdl-quit-event) :type ffi:+sdl-event-quit+))
       ;; The text pointer must live until the event is read: read them all here.
       (let ((events (loop repeat 13 collect (sdl3:poll-event))))
         (ok (null (sdl3:poll-event)) "thirteen events were queued, no more")
         (ok (equal '(:user :key-down :key-up :mouse-motion :mouse-button-down :mouse-button-up
                      :mouse-wheel :text-input :window :window :user :unknown :quit)
                    (mapcar (lambda (event) (getf event :type)) events))
             "each event is a plist with its :type, in the order they were pushed")
         (ok (every (lambda (event) (eq :type (first event))) events)
             "the plist starts with :type")
         (destructuring-bind (user key-down key-up motion button-down button-up wheel text
                              resized close-requested user-2 unknown quit)
             events
           (ok (eql 42 (getf user :code)) "user event: its code")
           (ok (eql 9 (getf user :window-id)))
           (ok (eql 77 (getf key-down :window-id)) "key down: window id")
           (ok (eql ffi:+sdl-scancode-a+ (getf key-down :scancode)) "scancode")
           (ok (eql ffi:+sdlk-a+ (getf key-down :key)) "keycode")
           (ok (eql #x41 (getf key-down :mod)) "modifiers")
           (ok (eq t (getf key-down :down)))
           (ok (eq nil (getf key-down :repeat :missing)))
           (ok (eql 78 (getf key-up :window-id)) "key up")
           (ok (eql 5 (getf key-up :scancode)))
           (ok (eql 98 (getf key-up :key)))
           (ok (eql #x2 (getf key-up :mod)))
           (ok (eq nil (getf key-up :down :missing)))
           (ok (eq t (getf key-up :repeat)))
           (ok (eql 5 (getf motion :window-id)) "mouse motion")
           (ok (eql 1 (getf motion :state)) "the buttons held")
           (ok (eql 10.5 (getf motion :x)) "coordinates are single floats")
           (ok (eql 20.25 (getf motion :y)))
           (ok (eql -1.5 (getf motion :xrel)))
           (ok (eql 2.0 (getf motion :yrel)))
           (ok (eql 6 (getf button-down :window-id)) "mouse button down")
           (ok (eql 3 (getf button-down :button)))
           (ok (eql 2 (getf button-down :clicks)))
           (ok (eq t (getf button-down :down)))
           (ok (eql 1.5 (getf button-down :x)))
           (ok (eql 2.5 (getf button-down :y)))
           (ok (eql 1 (getf button-up :button)) "mouse button up")
           (ok (eql 1 (getf button-up :clicks)))
           (ok (eq nil (getf button-up :down :missing)))
           (ok (eql 3.5 (getf button-up :x)))
           (ok (eql 4.5 (getf button-up :y)))
           (ok (eql 7 (getf wheel :window-id)) "mouse wheel")
           (ok (eql 0.5 (getf wheel :x)) "the amount scrolled")
           (ok (eql -1.0 (getf wheel :y)))
           (ok (eql 3.0 (getf wheel :mouse-x)) "where the pointer was")
           (ok (eql 4.0 (getf wheel :mouse-y)))
           (ok (eql ffi:+sdl-mousewheel-flipped+ (getf wheel :direction)))
           (ok (eql 8 (getf text :window-id)) "text input")
           (ok (equal "héllo ✓" (getf text :text)) "the text is a Lisp string, decoded from UTF-8")
           (ok (eq :resized (getf resized :event)) "window event: which one")
           (ok (eql 5 (getf resized :window-id)))
           (ok (eql 640 (getf resized :data1)))
           (ok (eql 480 (getf resized :data2)))
           (ok (eq :close-requested (getf close-requested :event)))
           (ok (eql 5 (getf close-requested :window-id)))
           (ok (eql -7 (getf user-2 :code)) "an event type above SDL_EVENT_USER is a user event too")
           (ok (equal (list :type :unknown :code ffi:+sdl-event-clipboard-update+) unknown)
               "an event this slice does not decode is (:type :unknown :code <its type>)")
           (ok (eq :quit (getf quit :type)))))))))

(deftest-parametrize text-that-is-not-utf-8-is-still-an-event
    ((octets first last) :ids ("surrogate" "cut-short" "stray-continuation" "overlong")
     ('(#x61 #xED #xA0 #x80 #xFF #x62) #\a #\b)
     ('(#x61 #xF0 #x9F #x98) #\a #\ufffd)
     ('(#x80 #x62) #\ufffd #\b)
     ('(#xC0 #x80 #x62) #\ufffd #\b))
  (call-in-sdl3
   '(:events)
   (lambda ()
     (drain-events)
     (cffi:with-foreign-object (text :uint8 (1+ (length octets)))
       (loop for octet in (append octets '(0))
             for index from 0
             do (setf (cffi:mem-aref text :uint8 index) octet))
       (ok (push-event '(:struct ffi:sdl-text-input-event)
                       :type ffi:+sdl-event-text-input+ :window-id 8 :text text))
       (ok (sdl3:push-user-event :code 5))
       (let* ((event (handler-case (sdl3:poll-event)
                       (error (condition) (list :type condition))))
              (string (getf event :text)))
         (ok (eq :text-input (getf event :type)) "no condition: the event is returned")
         (ok (eql 8 (getf event :window-id)))
         (ok (and (stringp string)
                  (find #\ufffd string)
                  (eql first (char string 0))
                  (eql last (char string (1- (length string)))))
             "the bad octets read as replacement characters, the rest as it is"))
       (ok (eql 5 (getf (sdl3:poll-event) :code)) "the next event follows")))))

(deftest nil-means-that-the-queue-is-empty
  ;; A poll that pumps leaves SDL's poll sentinel in the queue: SDL_PollEvent is
  ;; false there although events wait behind it.
  (call-in-sdl3
   '(:events)
   (lambda ()
     (flet ((user (code) (list :type :user :code code :window-id 0)))
       (drain-events)
       (dolist (next (list #'sdl3:poll-event
                           (lambda () (sdl3:wait-event 0))
                           (lambda () (sdl3:wait-event 1))))
         (ok (sdl3:push-user-event :code 1))
         (ok (equal (user 1) (sdl3:poll-event)))
         (ok (sdl3:push-user-event :code 2))
         (ok (sdl3:push-user-event :code 3))
         (ok (equal (user 2) (funcall next)) "an event that waits is returned, not NIL")
         (ok (equal (user 3) (funcall next)) "in queue order")
         (ok (null (funcall next)) "then the queue is empty"))))))

(deftest wait-event-times-out
  (call-in-sdl3
   '(:events)
   (lambda ()
     (drain-events)
     (let* ((start (get-internal-real-time))
            (event (sdl3:wait-event 200)))
       (ok (null event) "wait-event returns NIL when nothing came before the timeout")
       (ok (>= (seconds-since start) 0.15) "after waiting for it")
       (ok (< (seconds-since start) 5)))
     (ok (eq t (sdl3:push-user-event :code 5)) "push-user-event returns T")
     (let ((start (get-internal-real-time)))
       (ok (eql 5 (getf (sdl3:wait-event 10000) :code)) "an event already queued is returned")
       (ok (< (seconds-since start) 5) "at once"))
     (ok (eq t (sdl3:push-user-event)))
     (let ((event (sdl3:wait-event 10000)))
       (ok (eq :user (getf event :type)))
       (ok (eql 0 (getf event :code)) "push-user-event's code defaults to 0"))
     ;; With no timeout wait-event blocks until an event comes, so it is only
     ;; called once SDL itself says the queue holds one.
     (ok (push-event '(:struct ffi:sdl-user-event) :type ffi:+sdl-event-user+ :code 11))
     (let ((queued (ffi:sdl-has-events ffi:+sdl-event-user+ ffi:+sdl-event-last+)))
       (ok (eq t queued) "SDL has the pushed event")
       (when queued
         (ok (eql 11 (getf (sdl3:wait-event) :code))
             "with no timeout wait-event returns the next event"))))))

(deftest wake-from-another-thread
  (call-in-sdl3
   '(:events)
   (lambda ()
     (drain-events)
     (let* ((ui-thread (bordeaux-threads:current-thread))
            (start (get-internal-real-time))
            (poster (bordeaux-threads:make-thread
                     (lambda ()
                       (sleep 0.3)
                       (list (sdl3:push-user-event :code 42)
                             (eq ui-thread (bordeaux-threads:current-thread))))
                     :name "cl-stack-sdl3-test-poster"))
            ;; Blocks in SDL until the other thread's event arrives.
            (event (sdl3:wait-event 10000))
            (waited (seconds-since start)))
       (ok (equal '(t nil) (bordeaux-threads:join-thread poster))
           "push-user-event returned T on the other thread")
       (ok (eq :user (getf event :type)) "the event woke wait-event")
       (ok (eql 42 (getf event :code)) "with the code that was pushed")
       (ok (>= waited 0.2) "the loop was blocked until the event came")
       (ok (< waited 5) "and it came well before the timeout")
       (ok (null (sdl3:poll-event)) "one event, once")))))
