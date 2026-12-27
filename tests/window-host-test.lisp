(in-package #:cl-stack-sdl3/tests)

;;; The layer for a window host: event watches, the theme, the scales, the clipboard and
;;; the keys :mod and :character. Windows are hidden; the clipboard's text is put back.

(defmacro with-sdl3 ((&rest subsystems) &body body)
  `(call-in-sdl3 '(,@subsystems) (lambda () ,@body)))

(defmacro with-hidden-window ((window &optional (width 320) (height 240)) &body body)
  `(with-sdl3 (:video :events)
     (let ((,window (ffi:sdl-create-window "cl-stack-sdl3 test" ,width ,height
                                           ffi:+sdl-window-hidden+)))
       (ok (not (cffi:null-pointer-p ,window)) "a hidden window")
       (unwind-protect (progn ,@body)
         (ffi:sdl-destroy-window ,window)))))

(defmacro condition-of (type &body body)
  "The condition of TYPE that BODY signals, or NIL."
  `(handler-case (progn ,@body nil)
     (,type (condition) condition)))

(defun user-codes (events)
  (loop for event in events
        when (eq :user (getf event :type)) collect (getf event :code)))

;;; ---- event watches ----

(deftest a-watch-gets-what-poll-event-gets
  (with-sdl3 (:events)
    (drain-events)
    (let* ((seen '())
           (token (sdl3:add-event-watch (lambda (event) (push event seen)))))
      (ok token "a token")
      (sdl3:push-user-event :code 7)
      (push-event '(:struct ffi:sdl-window-event)
                  :type ffi:+sdl-event-window-resized+ :window-id 5 :data1 640 :data2 480)
      (push-event '(:struct ffi:sdl-common-event) :type ffi:+sdl-event-clipboard-update+)
      (ok (= 3 (length seen)) "called when the event is queued, before anyone polls")
      (ok (equal (reverse seen) (drain-events)) "the same plists, an unknown type too")
      (ok (sdl3:remove-event-watch token) "T: it was there")
      (sdl3:push-user-event :code 8)
      (ok (= 3 (length seen)) "not called any more")
      (ok (null (sdl3:remove-event-watch token)) "a second remove does nothing"))
    (ok (signals (sdl3:add-event-watch 42) 'type-error))))

(deftest two-watches-and-one-that-removes-itself
  (with-sdl3 (:events)
    (let ((order '()) (one nil) (two nil))
      (setf one (sdl3:add-event-watch (lambda (event)
                                        (push (list :one (getf event :code)) order)
                                        (sdl3:remove-event-watch one)))
            two (sdl3:add-event-watch (lambda (event)
                                        (push (list :two (getf event :code)) order))))
      (ok (not (eql one two)) "each has its own token")
      (sdl3:push-user-event :code 1)
      (sdl3:push-user-event :code 2)
      (ok (equal '((:one 1) (:two 1) (:two 2)) (reverse order)))
      (ok (null (sdl3:remove-event-watch one)) "it is gone")
      (ok (sdl3:remove-event-watch two)))))

(deftest a-watch-that-queues-and-adds
  (with-sdl3 (:events)
    (drain-events)
    (let ((late '()) (codes '()))
      (sdl3:add-event-watch (lambda (event)
                              (let ((code (getf event :code)))
                                (push code codes)
                                (when (= code 1)
                                  (sdl3:add-event-watch (lambda (event) (push (getf event :code) late)))
                                  (sdl3:push-user-event :code 2)))))
      (sdl3:push-user-event :code 1)
      (ok (equal '(1 2) (reverse codes)) "it is called inside itself for the event it queued")
      (ok (equal '(2) late))
      (ok (equal '(1 2) (sort (user-codes (drain-events)) #'<))))))

(deftest a-watch-on-another-thread
  (with-sdl3 (:events)
    (let* ((here (bordeaux-threads:current-thread))
           (thread nil) (quotient nil) (character :none)
           (token (sdl3:add-event-watch
                   (lambda (event)
                     (setf thread (bordeaux-threads:current-thread)
                           quotient (/ 1.0 *zero*)
                           character (getf event :character :missing)))))
           (poster (bordeaux-threads:make-thread
                    (lambda ()
                      ;; the raw call: this thread's own traps are on
                      (push-event '(:struct ffi:sdl-keyboard-event)
                                  :type ffi:+sdl-event-key-down+ :down t
                                  :scancode ffi:+sdl-scancode-a+ :key ffi:+sdlk-a+))
                    :name "cl-stack-sdl3-test-poster")))
      (ok (eq t (bordeaux-threads:join-thread poster)) "SDL took the event")
      (ok (and thread (not (eq here thread))) "on the thread that queues")
      (ok (and quotient (> quotient most-positive-single-float)) "with the float traps masked")
      (ok (null character) "the keyboard layout is not read off the main thread")
      (sdl3:remove-event-watch token)
      (ok (eql #\a (getf (find :key-down (drain-events) :key #'second) :character))
          "polled on the main thread, it is"))))

(deftest closing-removes-the-watches
  (let ((calls 0) (token nil))
    (flet ((watch (event) (declare (ignore event)) (incf calls)))
      (with-sdl3 (:events)
        (setf token (sdl3:add-event-watch #'watch))
        (sdl3:push-user-event)
        (ok (= 1 calls)))
      (ok (null (sdl3:remove-event-watch token)) "already removed")
      (let ((seen (condition-of sdl3:sdl3-call-error (sdl3:add-event-watch #'watch))))
        (ok seen "no watch while SDL is closed")
        (ok (equal "SDL_AddEventWatch" (and seen (sdl3:sdl3-call-error-function seen)))))
      (with-sdl3 (:events)
        (sdl3:push-user-event)
        (ok (= 1 calls) "not called in the next session")
        (let ((new (sdl3:add-event-watch #'watch)))
          (ok (null (sdl3:remove-event-watch token)) "an old token removes nothing new")
          (sdl3:push-user-event)
          (ok (= 2 calls))
          (ok (sdl3:remove-event-watch new)))))))

(deftest an-error-in-a-watch-is-signalled-by-the-next-read
  (with-sdl3 (:events)
    (drain-events)
    (let ((token (sdl3:add-event-watch
                  (lambda (event) (error "no luck with ~D" (getf event :code))))))
      (dolist (read (list #'sdl3:poll-event (lambda () (sdl3:wait-event 1000)) #'sdl3:wait-event))
        (ok (eq t (sdl3:push-user-event :code 1)) "the call that queues does not see it")
        (ok (eq t (sdl3:push-user-event :code 2)))
        (let ((seen (condition-of sdl3:sdl3-event-watch-error (funcall read))))
          (ok (typep seen 'sdl3:sdl3-error))
          (ok (search "no luck with 1" (princ-to-string seen)) "the first one, with its cause")
          (ok (typep (sdl3:sdl3-event-watch-error-cause seen) 'simple-error))
          (ok (eql 1 (sdl3:sdl3-event-watch-error-others seen)) "and how many came after it"))
        (ok (equal '(1 2) (user-codes (drain-events))) "signalled once, and no event is lost"))
      (sdl3:push-user-event :code 3)
      (sdl3:remove-event-watch token)
      (ok (eql 3 (getf (handler-bind ((sdl3:sdl3-event-watch-error #'continue)) (sdl3:poll-event))
                       :code))
          "CONTINUE goes on to the event"))))

(deftest no-exit-leaves-a-watch
  (with-sdl3 (:events)
    (drain-events)
    (let ((after nil))
      (ok (eq :pushed
              (block outside
                (sdl3:add-event-watch (lambda (event) (declare (ignore event))
                                        (return-from outside :left)))
                (sdl3:add-event-watch (lambda (event) (declare (ignore event)) (setf after t)))
                (sdl3:push-user-event)
                :pushed))
          "the exit stops at the watch")
      (ok after "SDL went on to the next watch"))
    (let ((seen (condition-of sdl3:sdl3-event-watch-error (sdl3:poll-event))))
      (ok seen "and it is not silent")
      (ok (typep (sdl3:sdl3-event-watch-error-cause seen)
                 ;; Miser refuses the exit where it starts, with a condition
                 #+miser 'control-error #-miser 'null)
          "the exit is all that caused it")
      (ok (plusp (length (princ-to-string seen)))))
    (ok (= 1 (length (drain-events))))))

(deftest closing-warns-of-an-error-nobody-saw
  (let ((warnings '()))
    (handler-bind ((warning (lambda (warning)
                              (push (list (and (search "unseen" (princ-to-string warning)) t)
                                          (ffi:sdl-was-init 0))
                                    warnings)
                              (muffle-warning warning))))
      (sdl3:open-sdl3 :subsystems '(:events))
      (sdl3:add-event-watch (lambda (event) (declare (ignore event)) (error "unseen")))
      (sdl3:push-user-event)
      (ok (eq t (sdl3:close-sdl3))))
    (ok (equal '((t 0)) warnings) "one warning, with the cause, when SDL is closed already")
    (with-sdl3 (:events)
      (ok (null (sdl3:poll-event)) "nothing of it is left for the next session"))))

(deftest a-watch-cannot-close-sdl
  (with-sdl3 (:events)
    (sdl3:add-event-watch (lambda (event) (declare (ignore event)) (sdl3:close-sdl3)))
    (sdl3:push-user-event)
    (let ((seen (condition-of sdl3:sdl3-event-watch-error (sdl3:poll-event))))
      (ok (typep (and seen (sdl3:sdl3-event-watch-error-cause seen)) 'sdl3:sdl3-call-error)
          "SDL holds its own lock there: it is an error, not a crash"))
    (ok (sdl3:poll-event) "SDL is still open")))

#+windows
(defun process-handle-count ()
  "The kernel handles this process holds (GetProcessHandleCount)."
  (cffi:with-foreign-object (count :uint32)
    (let ((process (cffi:foreign-funcall "GetCurrentProcess" :pointer)))
      (when (zerop (cffi:foreign-funcall "GetProcessHandleCount" :pointer process :pointer count :int))
        (error "GetProcessHandleCount failed")))
    (cffi:mem-ref count :uint32)))

(deftest open-and-close-leave-no-process-handle
  ;; SDL 3.4.22 forgot one event handle for each start of the video subsystem
  ;; (#5; patches/). A few handles of slack: Windows keeps some of its own.
  #+windows
  (flet ((cycles (n) (loop repeat n do (with-sdl3 (:video :events)))))
    (cycles 5)
    (let ((before (process-handle-count)))
      (cycles 30)
      (let ((more (- (process-handle-count) before)))
        (ok (< more 10) (format nil "~D more handles after 30 sessions" more)))))
  #-windows (skip "process handles are Windows'"))

(defun dig (depth)
  (declare (notinline dig))
  (1+ (dig (1+ depth))))

(deftest a-watch-that-exhausts-the-stack
  (with-sdl3 (:events)
    (drain-events)
    (let ((token (sdl3:add-event-watch (lambda (event) (declare (ignore event)) (dig 0)))))
      (dotimes (time 2)
        (ok (eq t (sdl3:push-user-event)))
        (let ((seen (condition-of sdl3:sdl3-event-watch-error (sdl3:poll-event))))
          (ok (typep (and seen (sdl3:sdl3-event-watch-error-cause seen)) 'storage-condition))))
      (sdl3:remove-event-watch token)
      (ok (= 2 (length (drain-events)))))))

(deftest a-failure-in-a-watch-on-another-thread
  (with-sdl3 (:events)
    (drain-events)
    (sdl3:add-event-watch (lambda (event) (declare (ignore event)) (error "over there")))
    (ok (eq t (bordeaux-threads:join-thread
               (bordeaux-threads:make-thread (lambda () (sdl3:push-user-event)))))
        "that thread goes on")
    (let ((seen (condition-of sdl3:sdl3-event-watch-error (sdl3:poll-event))))
      (ok (and seen (search "over there" (princ-to-string seen))) "SDL's thread hears of it"))))

(deftest watches-while-other-threads-queue
  (with-sdl3 (:events)
    (drain-events)
    (let* ((lock (bordeaux-threads:make-lock)) (count 0)
           (token (sdl3:add-event-watch (lambda (event) (declare (ignore event))
                                          (bordeaux-threads:with-lock-held (lock) (incf count)))))
           (threads (loop repeat 4
                          collect (bordeaux-threads:make-thread
                                   (lambda () (dotimes (code 200 :done)
                                                (sdl3:push-user-event :code code)))))))
      (loop repeat 200
            do (sdl3:remove-event-watch (sdl3:add-event-watch #'identity)))
      (ok (equal '(:done :done :done :done) (mapcar #'bordeaux-threads:join-thread threads)))
      (ok (= 800 count) "the watch that stayed saw every event, once")
      (ok (= 800 (length (drain-events))))
      (ok (sdl3:remove-event-watch token)))))

(deftest a-watch-sees-a-new-size-at-once
  (with-hidden-window (window)
    (let ((sizes '()))
      (sdl3:add-event-watch (lambda (event)
                              (when (eq :pixel-size-changed (getf event :event))
                                (push (multiple-value-list (sdl3:window-size-in-pixels window))
                                      sizes))))
      (ok (ffi:sdl-set-window-size window 500 260))
      (when (equal "x11" (video-driver))
        ;; the X server answers later: SDL_SyncWindow waits for it
        (ok (null sizes) "X11: SDL_SetWindowSize only asks")
        (ok (ffi:sdl-sync-window window)))
      (ok (equal (multiple-value-list (sdl3:window-size-in-pixels window)) (first sizes))
          "before the call returned, with no poll")
      (let ((density (sdl3:window-pixel-density window)))
        (ok (equal (list (* 500 density) (* 260 density)) (first sizes)) "the new size")))))

;;; ---- keys of the event plists ----

(defun key-character (scancode &optional (mod 0) (type ffi:+sdl-event-key-down+))
  "The :CHARACTER of a key event that SDL queued and POLL-EVENT read."
  (push-event '(:struct ffi:sdl-keyboard-event) :type type :scancode scancode :mod mod :down t)
  (getf (sdl3:poll-event) :character :missing))

(deftest-parametrize the-character-of-a-key
    ;; With no video there is no layout but SDL's own, the US one.
    ((title scancode mod expected)
     ("a letter" ffi:+sdl-scancode-a+ 0 #\a)
     ("with Shift" ffi:+sdl-scancode-a+ ffi:+sdl-kmod-lshift+ #\A)
     ("with the right Shift" ffi:+sdl-scancode-a+ ffi:+sdl-kmod-rshift+ #\A)
     ("with Caps Lock" ffi:+sdl-scancode-a+ ffi:+sdl-kmod-caps+ #\A)
     ("with Ctrl" ffi:+sdl-scancode-a+ ffi:+sdl-kmod-lctrl+ #\a)
     ("a digit with Shift" ffi:+sdl-scancode-1+ ffi:+sdl-kmod-lshift+ #\!)
     ("with Ctrl and Shift" ffi:+sdl-scancode-1+
      (logior ffi:+sdl-kmod-lctrl+ ffi:+sdl-kmod-lshift+) #\!)
     ("plus" ffi:+sdl-scancode-equals+ ffi:+sdl-kmod-lshift+ #\+)
     ("Space" ffi:+sdl-scancode-space+ ffi:+sdl-kmod-lshift+ #\Space)
     ("Enter" ffi:+sdl-scancode-return+ 0 nil)
     ("Escape" ffi:+sdl-scancode-escape+ 0 nil)
     ("Backspace" ffi:+sdl-scancode-backspace+ 0 nil)
     ("Tab" ffi:+sdl-scancode-tab+ 0 nil)
     ("Delete" ffi:+sdl-scancode-delete+ 0 nil)
     ("F1" ffi:+sdl-scancode-f1+ 0 nil)
     ("Shift alone" ffi:+sdl-scancode-lshift+ ffi:+sdl-kmod-lshift+ nil)
     ("the keypad" ffi:+sdl-scancode-kp-7+ ffi:+sdl-kmod-num+ nil)
     ("no key" ffi:+sdl-scancode-unknown+ 0 nil)
     ("a scancode SDL does not have" 100000 0 nil))
  (testing title
    (with-sdl3 (:events)
      (drain-events)
      (ok (eql expected (key-character scancode mod)))
      (ok (eql expected (key-character scancode mod ffi:+sdl-event-key-up+)) "released too"))))

(deftest the-character-with-the-person-s-layout
  (with-sdl3 (:video :events)
    (drain-events)
    (loop for scancode from 0 below ffi:+sdl-scancode-count+
          for character = (progn (push-event '(:struct ffi:sdl-keyboard-event)
                                             :type ffi:+sdl-event-key-down+ :scancode scancode
                                             :mod ffi:+sdl-kmod-lshift+ :down t)
                            (getf (find :key-down (drain-events) :key #'second)
                                  :character :missing))
          unless (or (null character) (and (characterp character) (graphic-char-p character)))
            collect (list scancode character) into wrong
          finally (ok (null wrong) (format nil "a graphic character or NIL~@[: ~S~]" wrong)))
    (ok (eql #\Space (key-character ffi:+sdl-scancode-space+)))))

(deftest the-modifiers-of-a-pointer-event
  (with-sdl3 (:events)
    (drain-events)
    (let ((before (ffi:sdl-get-mod-state))
          (held (logior ffi:+sdl-kmod-lshift+ ffi:+sdl-kmod-rctrl+))
          (seen '()))
      (unwind-protect
           (progn
             (ffi:sdl-set-mod-state held)
             (sdl3:add-event-watch (lambda (event) (push (getf event :mod) seen)))
             (push-event '(:struct ffi:sdl-mouse-motion-event) :type ffi:+sdl-event-mouse-motion+)
             (push-event '(:struct ffi:sdl-mouse-button-event)
                         :type ffi:+sdl-event-mouse-button-down+ :button 1 :down t)
             (push-event '(:struct ffi:sdl-mouse-button-event)
                         :type ffi:+sdl-event-mouse-button-up+ :button 1)
             (push-event '(:struct ffi:sdl-mouse-wheel-event)
                         :type ffi:+sdl-event-mouse-wheel+ :y 1.0)
             (ok (equal (list held held held held) seen) "in a watch")
             (ok (equal (list held held held held)
                        (mapcar (lambda (event) (getf event :mod)) (drain-events)))
                 "and from the queue"))
        (ffi:sdl-set-mod-state before)))))

;;; ---- the theme, the scales, the size ----

(defun theme-event ()
  (push-event '(:struct ffi:sdl-common-event) :type ffi:+sdl-event-system-theme-changed+)
  (find :system-theme-changed (drain-events) :key #'second))

(deftest the-system-s-theme
  (with-sdl3 (:events)
    (ok (null (sdl3:system-theme)) "NIL: SDL does not know it with no video")
    (ok (equal '(:type :system-theme-changed :theme nil) (theme-event))))
  (with-sdl3 (:video :events)
    (let ((theme (cond ((= (ffi:sdl-get-system-theme) ffi:+sdl-system-theme-dark+) :dark)
                       ((= (ffi:sdl-get-system-theme) ffi:+sdl-system-theme-light+) :light))))
      (ok (eq theme (sdl3:system-theme)))
      (ok (equal (list :type :system-theme-changed :theme theme) (theme-event))))))

(deftest-parametrize a-question-about-no-window
    ((question function)
     (#'sdl3:window-display-scale "SDL_GetWindowDisplayScale")
     (#'sdl3:window-pixel-density "SDL_GetWindowPixelDensity")
     (#'sdl3:window-size-in-pixels "SDL_GetWindowSizeInPixels"))
  (with-sdl3 (:video :events)
    (let ((seen (condition-of sdl3:sdl3-call-error (funcall question (cffi:null-pointer)))))
      (ok seen "SDL answers 0 or false: an error")
      (ok (equal function (sdl3:sdl3-call-error-function seen)))
      (ok (search "window" (sdl3:sdl3-call-error-message seen)) "with SDL's message"))))

(deftest the-scales-of-a-window
  (with-hidden-window (window)
    (flet ((in-96ths (float) (/ (round (* 96 (rational float))) 96)))
      (let ((scale (sdl3:window-display-scale window))
            (density (sdl3:window-pixel-density window)))
        (ok (typep scale '(rational (0))))
        (ok (= scale (in-96ths (ffi:sdl-get-window-display-scale window))))
        (ok (typep density '(rational (0))))
        (ok (= density (in-96ths (ffi:sdl-get-window-pixel-density window))))))))

(deftest the-size-of-a-window-in-pixels
  (with-hidden-window (window 400 300)
    (let ((density (sdl3:window-pixel-density window)))
      (ok (equal (list (* 400 density) (* 300 density))
                 (multiple-value-list (sdl3:window-size-in-pixels window)))))))

;;; ---- the clipboard ----

(defun call-with-clipboard (function)
  "FUNCTION, and the person's clipboard text back. A clipboard that holds something else
than text cannot be put back, so it is left alone."
  (flet ((raw-text ()
           (let ((pointer (ffi:sdl-get-clipboard-text)))
             (unwind-protect (cffi:foreign-string-to-lisp pointer :encoding :utf-8)
               (ffi:sdl-free pointer))))
         (kinds ()
           (cffi:with-foreign-object (count :size)
             (let ((pointer (ffi:sdl-get-clipboard-mime-types count)))
               (if (cffi:null-pointer-p pointer)
                   0
                   (prog1 (cffi:mem-ref count :size) (ffi:sdl-free pointer)))))))
    (let* ((had (ffi:sdl-has-clipboard-text)) (old (raw-text)))
      (cond ((and (uiop:os-macosx-p) (not (may-show-p)))
             (skip "a person's Mac: its clipboard is left alone"))
            ((and (not had) (plusp (kinds)))
             (skip "the clipboard holds something that is not text"))
            (t
             (unwind-protect (funcall function)
               (ffi:sdl-set-clipboard-text old)))))))

(deftest the-clipboard-s-text
  (with-hidden-window (window)
    (call-with-clipboard
     (lambda ()
       (let ((text (format nil "héllo Привет 日本 ~C" (code-char #x1D11E))))
         (if (and (equal "wayland" (video-driver)) (not (ffi:sdl-has-keyboard)))
             ;; a compositor without a seat, as weston's headless one, has no clipboard
             (let ((seen (condition-of sdl3:sdl3-call-error (setf (sdl3:clipboard-text) text))))
               (ok (equal "SDL_SetClipboardText" (and seen (sdl3:sdl3-call-error-function seen)))
                   "Wayland gives the clipboard to a seat only: an error without one")
               (ok (null (sdl3:clipboard-text)) "and no text"))
             (progn
               (ok (equal text (setf (sdl3:clipboard-text) text)) "SETF returns the text")
               (ok (equal text (sdl3:clipboard-text)))
               (ffi:sdl-set-clipboard-text "from outside")
               (ok (equal "from outside" (sdl3:clipboard-text)))
               (ok (null (setf (sdl3:clipboard-text) nil)))
               (ok (null (sdl3:clipboard-text)) "NIL empties it, and no text is NIL")
               (setf (sdl3:clipboard-text) "again")
               (ok (equal "" (setf (sdl3:clipboard-text) "")))
               (ok (null (sdl3:clipboard-text)) "so does the empty string")))
         (ok (signals (setf (sdl3:clipboard-text) 42) 'type-error)))))))

(deftest the-clipboard-without-video
  (with-sdl3 (:events)
    (ok (null (sdl3:clipboard-text)))
    (let ((seen (condition-of sdl3:sdl3-call-error (setf (sdl3:clipboard-text) "x"))))
      (ok seen)
      (ok (equal "SDL_SetClipboardText" (and seen (sdl3:sdl3-call-error-function seen)))))))

;;; ---- the check of a raw call ----

(deftest checking-a-raw-call
  (ok (eq t (sdl3:check-sdl3-call t "SDL_Something")))
  (ok (eql 0 (sdl3:check-sdl3-call 0 "SDL_Something")) "0 is a value")
  (let ((pointer (cffi:make-pointer 16)))
    (ok (eq pointer (sdl3:check-sdl3-call pointer "SDL_Something"))))
  (with-sdl3 (:video :events)
    (let ((seen (condition-of sdl3:sdl3-call-error
                  (sdl3:check-sdl3-call (ffi:sdl-get-window-from-id 4242) "SDL_GetWindowFromID"))))
      (ok seen "a null pointer")
      (ok (equal "SDL_GetWindowFromID" (sdl3:sdl3-call-error-function seen)))
      (ok (equal (ffi:sdl-get-error) (sdl3:sdl3-call-error-message seen))))
    (ok (signals (sdl3:check-sdl3-call (ffi:sdl-show-window (cffi:null-pointer)) "SDL_ShowWindow")
                 'sdl3:sdl3-call-error)
        "false")))
