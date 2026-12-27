(in-package #:cl-stack-sdl3/tests)

;;; Windows: the cases of tray-test.lisp in a Lisp of their own on a private desktop. There
;;; is no taskbar on it, so no icon shows, and no window of theirs can come to the front.

(deftest the-tray-cases-pass-on-a-private-desktop
  (if (not (fboundp 'cl-stack-accesskit.desktop:private-desktop-value))
      (skip "cl-stack-accesskit/desktop has its functions on SBCL only")
      (let ((cases (cl-stack-accesskit.desktop:private-desktop-value
                    "(run-tray-cases)"
                    :systems '("cl-stack-sdl3/tray-tests")
                    :package '#:cl-stack-sdl3/tests)))
        (loop for (name state) in cases
              do (if (eq :skipped state)
                     (skip name)
                     (ok (eq :passed state) (format nil "~A: ~(~A~)" name state))))
        (ok (find :passed cases :key #'second) (format nil "~D cases ran" (length cases))))))
