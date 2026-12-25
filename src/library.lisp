(in-package #:cl-stack-sdl3)

;;; The native library. The ASDF component (:native-library "SDL3" ...) of the
;;; system loads it from $CL_STACK_SDL3_NATIVE, native/ or lib/<pair>/. That
;;; component is optional, so a missing file is only a warning there. The
;;; last form of this file turns it into SDL3-LIBRARY-NOT-FOUND with the same
;;; search LOAD-SDL3-LIBRARY runs. The library is always opened by an absolute
;;; path, never through the system search path.

(defvar *loaded-library* nil
  "The library file LOAD-SDL3-LIBRARY loaded, when the ASDF component loaded none.")

(defun sdl3-platform ()
  "The overlay pair of this image, such as \"windows-amd64\"."
  (asdf-native:host-pair))

(defun sdl3-overlay ()
  "The overlay directory of this platform, relative to the system: \"lib/<pair>/\"."
  (format nil "lib/~A/" (sdl3-platform)))

(defun sdl3-library-path ()
  "The SDL3 library file that is loaded, or NIL."
  (or (asdf-native:library-loaded-path "cl-stack-sdl3" "SDL3")
      *loaded-library*))

(defun search-directories (directory)
  "DIRECTORY alone when given, else the three places of the contract in order."
  (if directory
      (list (uiop:ensure-directory-pathname directory))
      (let ((root (asdf:system-source-directory "cl-stack-sdl3"))
            (override (uiop:getenvp "CL_STACK_SDL3_NATIVE")))
        (append (and override (list (uiop:ensure-directory-pathname override)))
                (list (merge-pathnames "native/" root)
                      (merge-pathnames (sdl3-overlay) root))))))

(defun find-sdl3-library (directory)
  "The first library file that exists, or NIL; and every pathname looked for."
  (let ((tried (loop for place in (search-directories directory)
                     append (loop for name in (asdf-native:file-name-variants "SDL3")
                                  collect (merge-pathnames name place)))))
    (values (find-if #'uiop:file-exists-p tried) tried)))

(defun same-file-p (path other)
  "True when the truenames PATH and OTHER name one file. Windows file names are
case-insensitive, and TRUENAME there keeps the case it was given."
  (or (uiop:pathname-equal path other)
      (and (uiop:os-windows-p)
           (string-equal (uiop:native-namestring path) (uiop:native-namestring other)))))

(defun open-library (file)
  "Make FILE the loaded SDL3 library and return the loaded pathname. The file
that is loaded is not opened again. A file the linker refuses is CFFI's
LOAD-FOREIGN-LIBRARY-ERROR, with the linker's message."
  (let ((path (truename file))
        (loaded (sdl3-library-path)))
    (cond ((null loaded)
           (cffi:load-foreign-library path)
           (setf *loaded-library* path))
          ((same-file-p path (truename loaded))
           loaded)
          (t
           (error 'sdl3-library-already-loaded :loaded loaded :requested path)))))

(defun load-sdl3-library (&key directory)
  "Load the SDL3 library and return its pathname. With no DIRECTORY the search
is $CL_STACK_SDL3_NATIVE, native/, lib/<pair>/ of the system; with one, only
there. No file: SDL3-LIBRARY-NOT-FOUND, with the restarts USE-VALUE (a library
file to load), RETRY (search again) and CONTINUE (return NIL). A file given to
USE-VALUE that does not exist signals it again, with the same restarts."
  (let ((named nil))
    (loop
      (multiple-value-bind (found tried)
          (if named
              (values (and (uiop:file-exists-p named) named) (list named))
              (find-sdl3-library directory))
        (when found
          (return (open-library found)))
        (restart-case
            (error 'sdl3-library-not-found :platform (sdl3-platform)
                                           :overlay (sdl3-overlay)
                                           :tried tried)
          (use-value (file)
            :report "Load a library file you name."
            :interactive (lambda ()
                           (format *query-io* "~&SDL3 library file: ")
                           (finish-output *query-io*)
                           (list (pathname (read-line *query-io*))))
            (setf named (merge-pathnames file)))
          (retry ()
            :report "Search for the SDL3 library again."
            (setf named nil))
          (continue ()
            :report "Go on without the SDL3 library."
            (return nil)))))))

;; At ASDF load: the component found no library, so search as LOAD-SDL3-LIBRARY
;; does and signal what it signals.
(unless (sdl3-library-path)
  (load-sdl3-library))
