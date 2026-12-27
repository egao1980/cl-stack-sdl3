(in-package #:cl-stack-sdl3/tests)

;;; The tray. An icon here must never show in front of a person: on Windows this file is
;;; part of cl-stack-sdl3/tray-tests, which runs on a private desktop only (there is no
;;; taskbar there), elsewhere its cases run where MAY-SHOW-P says so. A selection is made
;;; with CLICK-TRAY-ENTRY.

(defun icon-pixels (width height &optional (red 200))
  "An opaque icon of one colour, RGBA."
  (let ((pixels (make-array (* 4 width height) :element-type '(unsigned-byte 8) :initial-element 255)))
    (loop for index from 0 below (length pixels) by 4 do (setf (aref pixels index) red))
    pixels))

(defun indicator-library-p ()
  "Whether this machine has what SDL opens for a tray on Linux."
  (flet ((there-p (&rest names)
           (some (lambda (name)
                   (handler-case (cffi:load-foreign-library name)
                     (cffi:load-foreign-library-error () nil)))
                 names)))
    (and (there-p "libgtk-3.so.0")
         (there-p "libayatana-appindicator3.so.1" "libappindicator3.so.1"))))

(defun call-with-tray (function)
  "Call FUNCTION with a new tray, or skip where one must not or cannot show."
  #+windows (cl-stack-accesskit.desktop:require-private-desktop)
  (cond ((and (not (uiop:os-windows-p)) (not (may-show-p)))
         (skip "a tray icon would show: CL_STACK_UI_MAY_SHOW is not 1"))
        ((and (uiop:os-unix-p) (not (uiop:os-macosx-p)) (not (indicator-library-p)))
         (skip "no GTK 3 or no app indicator library here"))
        (t
         (with-sdl3 (:video :events)
           (drain-events)
           (funcall function (sdl3:create-tray (icon-pixels 16 16) 16 16 :tooltip "héllo ✓"))))))

(defmacro with-tray ((tray) &body body)
  `(call-with-tray (lambda (,tray) ,@body)))

(deftest a-tray-with-an-icon-and-a-tooltip
  (with-tray (tray)
    (ok (equal "héllo ✓" (sdl3:tray-tooltip tray)))
    (ok (equal "other" (setf (sdl3:tray-tooltip tray) "other")))
    (ok (equal "other" (sdl3:tray-tooltip tray)))
    (ok (null (setf (sdl3:tray-tooltip tray) nil)))
    (ok (eq t (sdl3:set-tray-icon tray (icon-pixels 32 24 9) 32 24)) "another icon")
    (let ((other (sdl3:create-tray (icon-pixels 8 8) 8 8)))
      (ok (null (sdl3:tray-tooltip other)) "a second tray, with no tooltip")
      (ok (eq t (sdl3:destroy-tray other))))
    (ok (eq t (sdl3:destroy-tray tray)))
    (ok (null (sdl3:destroy-tray tray)) "once")
    (let ((seen (condition-of sdl3:sdl3-call-error (setf (sdl3:tray-tooltip tray) "x"))))
      (ok (search "destroyed" (princ-to-string seen)) "a tray that is gone says so"))))

(deftest a-tray-without-its-library
  (cond ((or (uiop:os-windows-p) (uiop:os-macosx-p))
         (skip "the system has a tray of its own"))
        ((indicator-library-p)
         (skip "GTK 3 and an app indicator library are here"))
        (t
         (with-sdl3 (:video :events)
           (let ((seen (condition-of sdl3:sdl3-call-error (sdl3:create-tray (icon-pixels 8 8) 8 8))))
             (ok seen "an error, and SDL goes on")
             (ok (equal "SDL_CreateTray" (and seen (sdl3:sdl3-call-error-function seen))))
             (ok (search "Could not load" (and seen (sdl3:sdl3-call-error-message seen)))
                 (format nil "~A" seen))
             (ok (sdl3:push-user-event :code 5))
             (ok (equal '(5) (user-codes (drain-events)))))))))

(deftest the-entries-of-a-tray
  (with-tray (tray)
    (let* ((open (sdl3:add-tray-entry tray "Öpen & go"))
           (check (sdl3:add-tray-entry tray "Check" :kind :checkbox :checked t))
           (line (sdl3:add-tray-entry tray nil :kind :separator))
           (more (sdl3:add-tray-entry tray "More" :kind :submenu))
           (inner (sdl3:add-tray-entry more "Inner" :kind :checkbox :enabled nil))
           (deep (sdl3:add-tray-entry more "Deeper" :kind :submenu)))
      (ok (equal (list open check line more) (sdl3:tray-entries tray)) "in order")
      (ok (equal (list inner deep) (sdl3:tray-entries more)))
      (ok (null (sdl3:tray-entries deep)))
      (ok (equal '(:button :checkbox :separator :submenu)
                 (mapcar #'sdl3:tray-entry-kind (sdl3:tray-entries tray))))
      (ok (equal "Öpen & go" (sdl3:tray-entry-label open)))
      (ok (null (sdl3:tray-entry-label line)))
      (ok (equal "Close" (setf (sdl3:tray-entry-label open) "Close")))
      (ok (equal "Close" (sdl3:tray-entry-label open)))
      (ok (eq t (sdl3:tray-entry-checked-p check)))
      (ok (null (setf (sdl3:tray-entry-checked-p check) nil)))
      (ok (null (sdl3:tray-entry-checked-p check)))
      (ok (null (sdl3:tray-entry-checked-p inner)))
      (ok (sdl3:tray-entry-enabled-p open))
      (ok (null (sdl3:tray-entry-enabled-p inner)))
      (ok (eq t (setf (sdl3:tray-entry-enabled-p inner) t)))
      (ok (sdl3:tray-entry-enabled-p inner))
      (testing "what an entry is not"
        (ok (signals (setf (sdl3:tray-entry-checked-p open) t) 'type-error))
        (ok (signals (setf (sdl3:tray-entry-label line) "x") 'type-error))
        (ok (signals (sdl3:add-tray-entry open "x") 'type-error) "a button has no entries")
        (ok (signals (sdl3:add-tray-entry tray "x" :kind :slider) 'type-error))
        (ok (signals (sdl3:add-tray-entry tray nil) 'type-error) "only a separator has no label")
        (ok (= 4 (length (sdl3:tray-entries tray))) "nothing was added"))
      (testing "removed"
        (ok (eq t (sdl3:remove-tray-entry more)))
        (ok (null (sdl3:remove-tray-entry more)) "once")
        (ok (equal (list open check line) (sdl3:tray-entries tray)))
        (let ((seen (condition-of sdl3:sdl3-call-error (setf (sdl3:tray-entry-label inner) "x"))))
          (ok (search "removed" (princ-to-string seen)) "with what was in it"))))))

(deftest an-entry-is-enabled-and-disabled
  ;; On macOS SDL changes this only for a checkbox: the entry is made anew there, with
  ;; all that is in it.
  (with-tray (tray)
    (let* ((calls '())
           (note (lambda (entry) (push (sdl3:tray-entry-label entry) calls)))
           (button (sdl3:add-tray-entry tray "Button" :function note))
           (menu (sdl3:add-tray-entry tray "Menu" :kind :submenu))
           (inner (sdl3:add-tray-entry menu "Inner" :kind :checkbox :function note))
           (last (sdl3:add-tray-entry tray "Last" :function note)))
      (setf (sdl3:tray-entry-checked-p inner) t)
      (dolist (entry (list button menu))
        (setf (sdl3:tray-entry-enabled-p entry) nil)
        (ok (null (sdl3:tray-entry-enabled-p entry))))
      (ok (null (sdl3:click-tray-entry button)) "a person cannot select it either")
      (ok (null calls))
      (setf (sdl3:tray-entry-enabled-p button) t
            (sdl3:tray-entry-enabled-p menu) t)
      (ok (sdl3:tray-entry-checked-p inner) "what is in a submenu keeps its state")
      (mapc #'sdl3:click-tray-entry (list button inner last))
      (ok (equal '("Last" "Inner" "Button") calls))
      (ok (equal (list button menu last) (sdl3:tray-entries tray)) "in the same order"))))

(deftest a-selection-calls-a-lisp-function
  (with-tray (tray)
    (let* ((calls '())
           (entry (sdl3:add-tray-entry tray "Go" :function (lambda (entry) (push entry calls))))
           (check (sdl3:add-tray-entry tray "Check" :kind :checkbox
                                                    :function (lambda (entry)
                                                                (push (sdl3:tray-entry-checked-p entry)
                                                                      calls))))
           (plain (sdl3:add-tray-entry tray "Nothing")))
      (ok (eq t (sdl3:click-tray-entry entry)))
      (ok (equal (list entry) calls) "with the entry")
      (setf calls '())
      (sdl3:click-tray-entry check)
      (sdl3:click-tray-entry check)
      (ok (equal '(nil t) calls) "a checkbox has its new state by then")
      (ok (eq t (sdl3:click-tray-entry plain)) "an entry without a function")
      (setf (sdl3:tray-entry-function plain) (lambda (entry)
                                               (declare (ignore entry))
                                               (push (/ *zero*) calls)))
      (sdl3:click-tray-entry plain)
      (ok (typep (first calls) 'float) "float traps are masked in it")
      (setf (sdl3:tray-entry-function plain) nil
            calls '())
      (sdl3:click-tray-entry plain)
      (ok (null calls) "and it can be taken away"))))

#+windows
(deftest a-selection-that-windows-reports
  ;; Windows tells a selection to the tray's own window as WM_COMMAND, with the number of the
  ;; entry. SDL does not say which number: all that it can have given are sent.
  (with-tray (tray)
    (let* ((calls '())
           (function (lambda (entry) (push (sdl3:tray-entry-label entry) calls)))
           (menu (sdl3:add-tray-entry tray "Menu" :kind :submenu)))
      (sdl3:add-tray-entry tray "One" :function function)
      (sdl3:add-tray-entry menu "Two" :kind :checkbox :function function)
      (sdl3:remove-tray-entry (sdl3:add-tray-entry tray "Gone" :function function))
      (drain-events)
      (cffi:with-foreign-string (class "SDL_TRAY" :encoding :utf-16le)
        ;; on this desktop, the private one, there is no other
        (let ((window (cffi:foreign-funcall "FindWindowW" :pointer class :pointer (cffi:null-pointer)
                                                          :pointer)))
          (ok (not (cffi:null-pointer-p window)) "the tray has a window")
          (loop for number from 1 to 500
                do (cffi:foreign-funcall "PostMessageW" :pointer window :uint32 #x111
                                                        :uint64 number :int64 0 :int))))
      (ok (null calls) "nothing is called before the events are read")
      (sdl3:poll-event)
      (ok (equal '("One" "Two") (sort (copy-list calls) #'string<))
          "inside POLL-EVENT, each once, and not the one that was removed"))))

(deftest an-error-in-a-selection-is-signalled-by-the-next-read
  (with-tray (tray)
    (let ((entry (sdl3:add-tray-entry tray "Bad" :function (lambda (entry)
                                                             (declare (ignore entry))
                                                             (error "no luck"))))
          (exit (sdl3:add-tray-entry tray "Exit")))
      (drain-events)
      (ok (eq t (sdl3:click-tray-entry entry)) "nothing comes through C")
      (sdl3:click-tray-entry entry)
      (sdl3:push-user-event :code 4)
      (let ((seen (condition-of sdl3:sdl3-tray-error (sdl3:poll-event))))
        (ok (typep seen 'sdl3:sdl3-callback-error))
        (ok (typep (sdl3:sdl3-callback-error-cause seen) 'simple-error))
        (ok (eql 1 (sdl3:sdl3-callback-error-others seen)))
        (ok (search "no luck" (princ-to-string seen))))
      (ok (equal '(4) (user-codes (drain-events))) "no event is lost")
      (ok (eq :came-back
              (catch 'out
                (setf (sdl3:tray-entry-function exit) (lambda (entry)
                                                        (declare (ignore entry))
                                                        (throw 'out :left)))
                (sdl3:click-tray-entry exit)
                :came-back))
          "a throw ends in the selection")
      (let ((seen (condition-of sdl3:sdl3-tray-error (sdl3:poll-event))))
        (ok seen)
        (ok (null (and seen (sdl3:sdl3-callback-error-cause seen))))))))

(deftest a-tray-destroyed-by-its-own-entry
  (with-tray (tray)
    (let* ((calls 0)
           (entry (sdl3:add-tray-entry tray "Quit" :function (lambda (entry)
                                                               (declare (ignore entry))
                                                               (incf calls)
                                                               (sdl3:destroy-tray tray)))))
      (ok (eq t (sdl3:click-tray-entry entry)))
      (ok (eql 1 calls))
      (ok (null (sdl3:destroy-tray tray)) "it is gone")
      (ok (signals (sdl3:click-tray-entry entry) 'sdl3:sdl3-call-error))
      (ok (eql 1 calls) "and nothing is called any more")
      (ok (find :quit (drain-events) :key #'second)
          "SDL queues :quit after the last tray when no window is shown"))))

(deftest closing-sdl-ends-the-trays
  (let ((left nil) (inside nil))
    (with-tray (tray)
      (let ((entry (sdl3:add-tray-entry tray "Close" :function
                                        (lambda (entry)
                                          (declare (ignore entry))
                                          (setf inside (condition-of sdl3:sdl3-call-error
                                                         (sdl3:close-sdl3)))))))
        (setf left tray)
        (sdl3:click-tray-entry entry)
        (ok (equal "SDL_Quit" (and inside (sdl3:sdl3-call-error-function inside)))
            "not from inside a selection")
        (ok (sdl3:tray-entries tray) "nothing was closed")))
    (when left
      (ok (null (sdl3:destroy-tray left)) "close-sdl3 destroyed it")
      (with-tray (tray)
        (ok (sdl3:add-tray-entry tray "New") "and the next session has its own")))))

(deftest what-create-tray-refuses
  ;; nothing shows: each is refused before SDL makes an icon
  (let ((pixels (icon-pixels 4 4)))
    (with-sdl3 (:events)
      (let ((seen (condition-of sdl3:sdl3-call-error (sdl3:create-tray pixels 4 4))))
        (ok (search "video" (princ-to-string seen)) "the menu needs the events of the video subsystem")))
    (with-sdl3 (:video :events)
      (ok (signals (sdl3:create-tray pixels 4 5) 'type-error) "four octets for each pixel")
      (ok (signals (sdl3:create-tray pixels 0 4) 'type-error))
      (ok (signals (sdl3:create-tray "icon" 1 1) 'type-error))
      (ok (signals (sdl3:create-tray pixels 4 4 :tooltip 3) 'type-error))
      (let ((seen (bordeaux-threads:join-thread
                   (bordeaux-threads:make-thread
                    (lambda ()
                      (condition-of sdl3:sdl3-call-error (sdl3:create-tray pixels 4 4)))))))
        (ok (search "main thread" (princ-to-string seen)) "only SDL's thread")))))
