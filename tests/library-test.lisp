(in-package #:cl-stack-sdl3/tests)

;;; The native library: found in the overlay and loaded at ASDF load, its
;;; version checked, and the conditions with their restarts.

;; First on purpose: nothing in this suite has asked for the library yet.
(deftest library-is-loaded-from-the-overlay-at-asdf-load
  (let ((path (sdl3:sdl3-library-path)))
    (ok (pathnamep path) "sdl3-library-path is a pathname once the system is loaded")
    (ok (uiop:absolute-pathname-p path) "the library was loaded by an absolute path")
    (ok (probe-file path) "the loaded library file exists")
    (ok (member (uiop:pathname-directory-pathname (truename path)) (overlay-directories)
                :test #'uiop:pathname-equal)
        "it comes from $CL_STACK_SDL3_NATIVE, native/ or lib/<platform>/, not from the system search path")
    (ok (cffi:foreign-symbol-pointer "SDL_GetVersion") "SDL's symbols resolve with no further call")
    (ok (equal (truename path) (truename (sdl3:load-sdl3-library)))
        "load-sdl3-library with no directory returns the loaded library")))

(deftest platform-is-an-overlay-pair
  (let ((platform (sdl3:sdl3-platform)))
    (ok (stringp platform))
    (ok (member platform *supported-platforms* :test #'string=)
        "a pair cl-stack-sdl3 ships an overlay for")))

(deftest version-matches-the-pin
  (ok (string= "3.4.22" (header-version)) "the vendored headers are SDL 3.4.22")
  (ok (eql 3004022 (ffi:sdl-get-version)) "SDL_GetVersion of the loaded library")
  (ok (string= (header-version) (ffi:sdl3-header-version))
      "the bindings record the SDL version they were generated from")
  (ok (equal "3.4.22" (sdl3:check-sdl3-version))
      "check-sdl3-version returns the library's version when it is the header's")
  (ok (equal "3.4.22" (sdl3:check-sdl3-version "3.4.22")))
  (ok (prefix-p "3.4.22." (asdf:component-version (asdf:find-system "cl-stack-sdl3")))
      "the system version is the SDL version plus the package revision"))

(deftest version-mismatch-is-an-error-with-continue
  (ok (signals (sdl3:check-sdl3-version "9.9.9") 'sdl3:sdl3-version-mismatch))
  (ok (signals (sdl3:check-sdl3-version "9.9.9") 'sdl3:sdl3-error))
  (ok (signals (sdl3:check-sdl3-version "3.4.2") 'sdl3:sdl3-version-mismatch)
      "a prefix of the version is not the version")
  (let ((seen nil) (restarts '()) (result :unset))
    (handler-bind ((sdl3:sdl3-version-mismatch
                     (lambda (condition)
                       (setf seen condition
                             restarts (mapcar #'restart-name (compute-restarts condition)))
                       (continue condition))))
      (setf result (sdl3:check-sdl3-version "9.9.9")))
    (ok seen "the handler saw the condition")
    (ok (typep seen 'error))
    (ok (member 'continue restarts) "restart continue")
    (ok (equal "9.9.9" (sdl3:sdl3-version-mismatch-expected seen)))
    (ok (equal "3.4.22" (sdl3:sdl3-version-mismatch-actual seen)))
    (ok (search "9.9.9" (princ-to-string seen)) "the report names the version asked for")
    (ok (search "3.4.22" (princ-to-string seen)) "and the version loaded")
    (ok (equal "3.4.22" result) "continue accepts the loaded library and returns its version")))

(deftest missing-library-is-an-error-naming-platform-and-overlay
  (call-with-empty-directory
   (lambda (directory)
     (let ((seen nil) (restarts '()) (result :unset))
       (handler-bind ((sdl3:sdl3-library-not-found
                        (lambda (condition)
                          (setf seen condition
                                restarts (mapcar #'restart-name (compute-restarts condition)))
                          (continue condition))))
         (setf result (sdl3:load-sdl3-library :directory directory)))
       (ok seen "an empty directory signals sdl3-library-not-found")
       (ok (typep seen 'sdl3:sdl3-error))
       (ok (typep seen 'error))
       (let ((platform (sdl3:sdl3-library-not-found-platform seen))
             (overlay (sdl3:sdl3-library-not-found-overlay seen))
             (tried (sdl3:sdl3-library-not-found-tried seen))
             (report (princ-to-string seen)))
         (ok (equal (sdl3:sdl3-platform) platform) "the condition carries the platform pair")
         (ok (equal (format nil "lib/~A/" (sdl3:sdl3-platform)) overlay)
             "the condition carries the overlay directory of this platform")
         (ok (and (consp tried) (every #'pathnamep tried)) "it lists the files it looked for")
         (ok (every (lambda (path) (uiop:subpathp path directory)) tried)
             "with :directory it looks nowhere else")
         (ok (search platform report) "the report names the platform")
         (ok (search overlay report) "the report names the overlay")
         (ok (search "cl-stack-sdl3" report) "the report names the system"))
       (ok (member 'use-value restarts) "restart use-value")
       (ok (member 'continue restarts) "restart continue")
       (ok (member 'sdl3:retry restarts) "restart retry")
       (ok (null result) "continue returns NIL: nothing was loaded")))))

(deftest missing-library-use-value-loads-the-given-file
  (call-with-empty-directory
   (lambda (directory)
     (let ((loaded (sdl3:sdl3-library-path)) (result :unset))
       (handler-bind ((sdl3:sdl3-library-not-found
                        (lambda (condition)
                          (use-value loaded condition))))
         (setf result (sdl3:load-sdl3-library :directory directory)))
       (ok (pathnamep result) "use-value returns the pathname it loaded")
       (ok (equal (truename loaded) (truename result)))
       (ok (equal (truename loaded) (truename (sdl3:sdl3-library-path)))
           "sdl3-library-path still names the loaded library")))))

(deftest the-loaded-library-in-another-case-is-the-same-file
  (if (uiop:os-windows-p)
      (let* ((loaded (sdl3:sdl3-library-path))
             (directory (namestring (uiop:pathname-directory-pathname loaded))))
        (dolist (spelling (list (string-upcase directory) (string-downcase directory)))
          (let ((result (handler-case (sdl3:load-sdl3-library :directory spelling)
                          (sdl3:sdl3-error (condition) condition))))
            (ok (pathnamep result) (format nil "~A is no second library" spelling))
            (ok (and (pathnamep result)
                     (string-equal (namestring loaded) (namestring result)))
                "the loaded file is returned"))))
      (skip "file names are case-sensitive here")))

(deftest missing-library-retry-searches-again
  (call-with-empty-directory
   (lambda (directory)
     (let ((signals 0) (result :unset))
       (handler-bind ((sdl3:sdl3-library-not-found
                        (lambda (condition)
                          (incf signals)
                          (if (= signals 1)
                              (invoke-restart (find-restart 'sdl3:retry condition))
                              (continue condition)))))
         (setf result (sdl3:load-sdl3-library :directory directory)))
       (ok (= 2 signals) "retry searched the directory again and signalled again")
       (ok (null result))))))

(deftest missing-library-use-value-of-a-missing-file-signals-again
  (call-with-empty-directory
   (lambda (directory)
     (let ((missing (merge-pathnames "nope.dll" directory))
           (loaded (sdl3:sdl3-library-path))
           (tried '()) (restarts '()) (result :unset))
       (handler-bind ((sdl3:sdl3-library-not-found
                        (lambda (condition)
                          (push (sdl3:sdl3-library-not-found-tried condition) tried)
                          (push (mapcar #'restart-name (compute-restarts condition)) restarts)
                          (case (length tried)
                            (1 (use-value (namestring missing) condition))
                            (2 (invoke-restart (find-restart 'sdl3:retry condition)))
                            (3 (use-value missing condition))
                            (4 (use-value loaded condition))
                            (t (continue condition))))))
         (setf result (handler-case (sdl3:load-sdl3-library :directory directory)
                        (file-error (condition) condition))))
       (setf tried (reverse tried))
       (ok (not (typep result 'condition)) "no file-error escapes")
       (ok (= 4 (length tried)) "each file that is not there signals sdl3-library-not-found again")
       (ok (every (lambda (names)
                    (subsetp '(use-value sdl3:retry continue) names))
                  restarts)
           "with use-value, retry and continue every time")
       (ok (equal (list missing) (second tried)) "it names the file that was given")
       (ok (equal (first tried) (third tried)) "retry goes back to the search")
       (ok (and (pathnamep result) (equal (truename loaded) (truename result)))
           "a file that exists ends it")))))

(deftest float-traps-are-masked-inside-the-wrapper
  (ok (macro-function 'sdl3:with-sdl3-float-traps) "with-sdl3-float-traps is a macro")
  (let ((quotient (sdl3:call-with-sdl3-float-traps (lambda () (/ 1d0 *zero*)))))
    (ok (float-features:float-infinity-p quotient)
        "division by zero gives an infinity and does not trap"))
  (let ((quotient (sdl3:with-sdl3-float-traps (/ 1d0 *zero*))))
    (ok (float-features:float-infinity-p quotient) "the macro masks the same traps"))
  (ok (equal '(1 2) (multiple-value-list (sdl3:call-with-sdl3-float-traps (lambda () (values 1 2)))))
      "the wrapper returns the thunk's values")
  (ok (equal '(1 2) (multiple-value-list (sdl3:with-sdl3-float-traps (values 1 2))))))
