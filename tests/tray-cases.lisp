(in-package #:cl-stack-sdl3/tests)

;;; The first file of cl-stack-sdl3/tray-tests: which cases tray-test.lisp adds after it,
;;; and how the Lisp on the private desktop runs them.

(defvar *cases-without-a-tray* (suite-tests (find-suite '#:cl-stack-sdl3/tests))
  "What was there before tray-test.lisp was loaded.")

(defun run-tray-cases ()
  "Run the cases of tray-test.lisp: ((NAME STATE)...), a string and :PASSED, :FAILED,
:SKIPPED or :NO-RESULT. On a private desktop only."
  (cl-stack-accesskit.desktop:require-private-desktop)
  (let* ((names (set-difference (suite-tests (find-suite '#:cl-stack-sdl3/tests))
                                *cases-without-a-tray*))
         (results (nth-value 1 (run-tests names))))
    (loop for name in names
          for result = (find name results :key #'test-name)
          collect (list (string-downcase name)
                        (cond ((null result) :no-result)
                              ((typep result 'failed-test) :failed)
                              ((passed-tests result) :passed)
                              ((pending-tests result) :skipped)
                              (t :no-result))))))
