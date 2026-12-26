(in-package #:cl-stack-sdl3/tests)

;;; Text input with an input method. The events are pushed into SDL's own queue; no input
;;; method, no focus, no visible window. What a text service does with the input scope is
;;; not tested here: a person checks that.

(defun call-with-c-texts (octet-lists function)
  "Call FUNCTION with a pointer to a C array of NUL-terminated texts, one for each list of octets."
  (let ((pointers (loop for octets in octet-lists
                        for pointer = (cffi:foreign-alloc :uint8 :count (1+ (length octets)))
                        do (loop for octet in (append octets '(0))
                                 for index from 0
                                 do (setf (cffi:mem-aref pointer :uint8 index) octet))
                        collect pointer)))
    (unwind-protect
         (cffi:with-foreign-object (array :pointer (1+ (length pointers)))
           (loop for pointer in (append pointers (list (cffi:null-pointer)))
                 for index from 0
                 do (setf (cffi:mem-aref array :pointer index) pointer))
           (funcall function array))
      (mapc #'cffi:foreign-free pointers))))

;;; ---- the events ----

(deftest-parametrize text-editing-events
    ((octets start length text expected-start expected-length)
     :ids ("ascii" "kana" "astral" "over" "not-set" "not-utf-8" "cut-short")
     ('(#x61 #x62 #x63) 1 2 "abc" 1 2)
     ('(#xE3 #x81 #x8B #xE3 #x81 #xAA) 2 0 (coerce '(#\u304b #\u306a) 'string) 2 0)
     ;; START and LENGTH count characters: neither octets nor UTF-16 units
     ('(#x61 #xF0 #x9F #x98 #x80 #x62) 2 1 (coerce (list #\a (code-char #x1F600) #\b) 'string) 2 1)
     ('() 0 0 "" 0 0)
     ('(#x61) -1 -1 "a" nil nil)
     ('(#x61 #xFF #x62) 1 1 (coerce '(#\a #\ufffd #\b) 'string) 1 1)
     ('(#x61 #xF0 #x9F #x98) 0 1 (coerce '(#\a #\ufffd #\ufffd #\ufffd) 'string) 0 1))
  (with-sdl3 (:events)
    (drain-events)
    (call-with-c-texts
     (list octets)
     (lambda (texts)
       (ok (push-event '(:struct ffi:sdl-text-editing-event)
                       :type ffi:+sdl-event-text-editing+ :window-id 8
                       :text (cffi:mem-ref texts :pointer) :start start :length length))
       (ok (equal (list :type :text-editing :window-id 8 :text text
                        :start expected-start :length expected-length)
                  (sdl3:poll-event)))
       (ok (null (sdl3:poll-event)) "one event")))))

(deftest-parametrize text-editing-candidates-events
    ((octet-lists selected horizontal candidates expected-selected)
     :ids ("three" "none-selected" "none" "not-utf-8")
     ('((#x31 #x20 #x61) (#xF0 #x9F #x98 #x80) ()) 1 t
      (list "1 a" (string (code-char #x1F600)) "") 1)
     ('((#x61)) -1 nil '("a") nil)
     ('() -1 nil '() nil)
     ('((#xFF) (#x62)) 0 nil (list (string #\ufffd) "b") 0))
  (with-sdl3 (:events)
    (drain-events)
    (call-with-c-texts
     octet-lists
     (lambda (texts)
       (ok (push-event '(:struct ffi:sdl-text-editing-candidates-event)
                       :type ffi:+sdl-event-text-editing-candidates+ :window-id 8
                       ;; SDL sends a null pointer for a list that closes
                       :candidates (if octet-lists texts (cffi:null-pointer))
                       :num-candidates (length octet-lists)
                       :selected-candidate selected :horizontal horizontal))
       (ok (equal (list :type :text-editing-candidates :window-id 8 :candidates candidates
                        :selected expected-selected :horizontal horizontal)
                  (sdl3:poll-event)))
       (ok (null (sdl3:poll-event)) "one event")))))

;;; ---- on and off ----

(deftest-parametrize text-input-starts-with-each-type
    ((type)
     (:text) (:name) (:email) (:username) (:password) (:password-visible)
     (:number) (:number-password) (:number-password-visible))
  (with-hidden-window (window)
    (ok (not (sdl3:text-input-active-p window)) "off in a new window")
    (ok (sdl3:start-text-input window :type type :multiline t))
    (ok (eq t (sdl3:text-input-active-p window)))
    (ok (sdl3:start-text-input window) "again, with the default type")
    (ok (sdl3:text-input-active-p window))
    (ok (sdl3:stop-text-input window))
    (ok (null (sdl3:text-input-active-p window)))
    (ok (sdl3:stop-text-input window) "stopping twice is no error")))

(deftest an-unknown-type-of-text-input
  (with-hidden-window (window)
    (dolist (type '(:phone nil 0 "text"))
      (ok (condition-of type-error (sdl3:start-text-input window :type type))
          (format nil "~S is no type of text input" type)))
    (ok (not (sdl3:text-input-active-p window)) "and nothing started")))

(deftest clearing-the-composition
  (with-hidden-window (window)
    (ok (sdl3:clear-composition window) "before the first start")
    (sdl3:start-text-input window)
    (ok (sdl3:clear-composition window) "with no composition")
    (ok (sdl3:text-input-active-p window) "text input stays on")))

(deftest the-text-input-area
  (with-hidden-window (window)
    (ok (equal '(0 0 0 0 0) (multiple-value-list (sdl3:text-input-area window))) "a new window")
    (ok (sdl3:set-text-input-area window 10 -20 300 40 :cursor 7))
    (ok (equal '(10 -20 300 40 7) (multiple-value-list (sdl3:text-input-area window))))
    (sdl3:start-text-input window)
    (ok (sdl3:set-text-input-area window 1 2 3 4) "while text input is on")
    (ok (equal '(1 2 3 4 0) (multiple-value-list (sdl3:text-input-area window))) "the cursor is 0")
    (ok (condition-of type-error (sdl3:set-text-input-area window 1.5 2 3 4)))
    (ok (condition-of type-error (sdl3:set-text-input-area window 1 2 3 4 :cursor (expt 2 31))))
    (ok (equal '(1 2 3 4 0) (multiple-value-list (sdl3:text-input-area window))) "nothing changed")))

(deftest-parametrize text-input-of-no-window
    ((call function)
     (#'sdl3:start-text-input "SDL_StartTextInputWithProperties")
     (#'sdl3:stop-text-input "SDL_StopTextInput")
     (#'sdl3:text-input-active-p "SDL_TextInputActive")
     (#'sdl3:clear-composition "SDL_ClearComposition")
     (#'sdl3:text-input-area "SDL_GetTextInputArea")
     ((lambda (window) (sdl3:set-text-input-area window 1 2 3 4)) "SDL_SetTextInputArea"))
  (with-sdl3 (:video :events)
    (let ((seen (condition-of sdl3:sdl3-call-error (funcall call (cffi:null-pointer)))))
      (ok seen "an error")
      (ok (equal function (and seen (sdl3:sdl3-call-error-function seen))))
      (ok (and seen (search "window" (sdl3:sdl3-call-error-message seen))) "with SDL's message"))))

(deftest an-error-of-an-earlier-call-is-not-text-input-s
  (with-hidden-window (window)
    (ok (not (ffi:sdl-show-window (cffi:null-pointer))) "SDL has an error text now")
    (ok (null (sdl3:text-input-active-p window)) "NIL, not an error")))

#+windows
(deftest the-input-scope-that-windows-refuses
  (with-hidden-window (window)
    (let* ((name "SDL.window.win32.hwnd")
           (properties (ffi:sdl-get-window-properties window))
           (hwnd (ffi:sdl-get-pointer-property properties name (cffi:null-pointer))))
      (ok (not (cffi:null-pointer-p hwnd)))
      ;; the property says which window is meant: 1 is none
      (ffi:sdl-set-pointer-property properties name (cffi:make-pointer 1))
      (unwind-protect
           (let ((seen (condition-of sdl3:sdl3-call-error
                         (sdl3:start-text-input window :type :password))))
             (ok (equal "SetInputScope" (and seen (sdl3:sdl3-call-error-function seen))))
             (ok (and seen (search "HRESULT" (sdl3:sdl3-call-error-message seen))))
             (ok (not (sdl3:text-input-active-p window))
                 "no password goes to a text service that was not told"))
        (ffi:sdl-set-pointer-property properties name hwnd))
      (ok (sdl3:start-text-input window :type :password) "and with the window's own handle it starts"))))
