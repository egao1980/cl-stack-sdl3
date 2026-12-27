(in-package #:cl-stack-sdl3.generator)

;;; Writing src/bindings.lisp. The text is built with FORMAT from strings and
;;; integers only, so it does not depend on the printer or the package of the
;;; image that runs the generator. No date, no path, no implementation name.

(defun include-directory ()
  "The include directory of the vendored SDL headers: they are in SDL3/ under it."
  (asdf:system-relative-pathname "cl-stack-sdl3/generator" "vendor/sdl3/include/"))

(defun bindings-file ()
  "The generated file: src/bindings.lisp of cl-stack-sdl3."
  (asdf:system-relative-pathname "cl-stack-sdl3/generator" "src/bindings.lisp"))

(defun bound-headers ()
  "A fresh list of the headers the binding covers, in binding order. A string is
a whole header. A list is a header and the only functions taken from it."
  (list (list "SDL_stdinc.h" "SDL_malloc" "SDL_free" "SDL_StepUTF8" "SDL_StepBackUTF8" "SDL_UCS4ToUTF8")
        "SDL_error.h" "SDL_version.h" "SDL_log.h" "SDL_hints.h" "SDL_properties.h"
        "SDL_init.h" "SDL_timer.h" "SDL_rect.h" "SDL_video.h" "SDL_scancode.h"
        "SDL_keycode.h" "SDL_keyboard.h" "SDL_mouse.h" "SDL_events.h" "SDL_clipboard.h"
        "SDL_dialog.h" "SDL_vulkan.h" "SDL_metal.h"
        ;; the icon of the tray
        (list "SDL_pixels.h" "SDL_GetPixelFormatForMasks")
        (list "SDL_surface.h" "SDL_CreateSurfaceFrom" "SDL_DestroySurface")
        "SDL_tray.h"))

;;; --- names ---

(defun lisp-name (c-name)
  "C-NAME in lower case, _ as -, and a - before an upper-case letter that
follows a lower-case letter or a digit, and before the last letter of an
upper-case run that a lower-case letter follows."
  (let ((name (with-output-to-string (out)
                (loop for index from 0 below (length c-name)
                      for char = (char c-name index)
                      for previous = (and (plusp index) (char c-name (1- index)))
                      for next = (and (< (1+ index) (length c-name)) (char c-name (1+ index)))
                      do (cond ((char= char #\_) (write-char #\- out))
                               (t (when (and previous
                                             (upper-case-p char)
                                             (or (lower-case-p previous)
                                                 (digit-char-p previous)
                                                 (and (upper-case-p previous)
                                                      next
                                                      (lower-case-p next))))
                                    (write-char #\- out))
                                  (write-char (char-downcase char) out)))))))
    (unless (and (plusp (length name))
                 (every (lambda (char)
                          (or (char<= #\a char #\z) (char<= #\0 char #\9) (char= char #\-)))
                        name))
      (error "~S does not give a Lisp name: ~S." c-name name))
    name))

(defun constant-name (c-name)
  (format nil "+~A+" (substitute #\- #\_ (string-downcase c-name))))

(defun check-distinct (names what)
  (let ((seen (make-hash-table :test #'equal)))
    (dolist (name names)
      (when (gethash name seen)
        (error "Two ~A give the Lisp name ~A." what name))
      (setf (gethash name seen) t))))

;;; --- types ---

(defparameter *builtin-types*
  '(("void" . nil) ("char" . nil)       ; only behind a pointer
    ("bool" . "(:boolean :uint8)")
    ("int" . ":int") ("float" . ":float") ("double" . ":double")
    ("size_t" . ":size") ("intptr_t" . ":intptr")
    ("int8_t" . ":int8") ("int16_t" . ":int16") ("int32_t" . ":int32") ("int64_t" . ":int64")
    ("uint8_t" . ":uint8") ("uint16_t" . ":uint16") ("uint32_t" . ":uint32") ("uint64_t" . ":uint64")
    ("Sint8" . ":int8") ("Sint16" . ":int16") ("Sint32" . ":int32") ("Sint64" . ":int64")
    ("Uint8" . ":uint8") ("Uint16" . ":uint16") ("Uint32" . ":uint32") ("Uint64" . ":uint64"))
  "The C types the generator knows by itself, with the CFFI type of each. They
come before a typedef of the same name.")

(defun value-type (base types aggregates context)
  "The CFFI type, as text, of a value of the C type BASE. AGGREGATES are the
structs a value may have, already written: none for a parameter or a result."
  (loop repeat 32                       ; a longer chain of typedefs is a circle
        do (let ((builtin (assoc base *builtin-types* :test #'string=))
                 (kind (gethash base types)))
             (cond ((cdr builtin)
                    (return-from value-type (cdr builtin)))
                   (builtin
                    (error "A value of type ~A in~%  ~A" base context))
                   ((eq kind :enum)
                    (return-from value-type ":int"))
                   ((eq kind :pointer)
                    (return-from value-type ":pointer"))
                   ((c-type-p kind)
                    (setf base (c-type-base kind)))
                   (kind
                    (let ((aggregate (find base aggregates :key #'aggregate-name :test #'string=)))
                      (unless aggregate
                        (error "~A is passed, returned or held by value in~%  ~A" base context))
                      (return-from value-type
                        (format nil "(~(~S~) ~A)" (aggregate-kind aggregate) (lisp-name base)))))
                   (t
                    (error "Unknown type ~A in~%  ~A" base context)))))
  (error "The typedef of ~A does not end in a type, in~%  ~A" base context))

(defun ffi-type (type role types context &optional aggregates)
  "The CFFI type of the C-TYPE, as text. ROLE is :PARAMETER, :RESULT or :MEMBER.
A type the headers do not name is an error, behind a pointer too: the generator
does not guess."
  (let ((base (c-type-base type)))
    (cond ((zerop (c-type-stars type))
           (if (and (eq role :result) (string= base "void"))
               ":void"
               (value-type base types aggregates context)))
          ((not (or (assoc base *builtin-types* :test #'string=) (gethash base types)))
           (error "Unknown type ~A in~%  ~A" base context))
          ((and (string= base "char")
                (c-type-const-p type)
                (= 1 (c-type-stars type))
                (not (eq role :member)))
           ":string")
          (t ":pointer"))))

(defun c-type-text (type)
  (format nil "~:[~;const ~]~A~@[ ~A~]"
          (c-type-const-p type)
          (c-type-base type)
          (and (plusp (c-type-stars type))
               (make-string (c-type-stars type) :initial-element #\*))))

(defun prototype-text (prototype)
  "The prototype in one normal form, for the docstring."
  (format nil "~A ~A(~:[void~;~:*~{~A~^, ~}~])"
          (c-type-text (prototype-result prototype))
          (prototype-name prototype)
          (loop for parameter in (prototype-parameters prototype)
                collect (format nil "~A~@[ ~A~]"
                                (c-type-text (parameter-type parameter))
                                (parameter-name parameter)))))

(defun parameter-lisp-names (prototype)
  (let ((names (loop for parameter in (prototype-parameters prototype)
                     for position from 1
                     collect (if (parameter-name parameter)
                                 (lisp-name (parameter-name parameter))
                                 (format nil "arg~D" position)))))
    (check-distinct names (format nil "parameters of ~A" (prototype-name prototype)))
    names))

;;; --- the file ---

(defun headers-version (bindings)
  "MAJOR.MINOR.MICRO from the three version macros of the bound headers."
  (format nil "~{~D~^.~}"
          (loop for name in '("SDL_MAJOR_VERSION" "SDL_MINOR_VERSION" "SDL_MICRO_VERSION")
                collect (or (gethash name (bindings-values-by-name bindings))
                            (error "The bound headers do not define ~A." name)))))

(defun emit-package (names out)
  (format out "(cl:defpackage #:cl-stack-sdl3.ffi~%  (:use)~%")
  (format out "  (:documentation \"Generated SDL3 bindings: one function per fixed-arity prototype, one constant per enum member and integer macro, and one foreign struct per struct with members, of the bound headers. Never edited by hand.\")~%")
  (format out "  (:export~{~%   #:~A~}))~%~%" (remove-duplicates names :test #'string= :from-end t))
  (format out "(cl:in-package #:cl-stack-sdl3.ffi)~%"))

(defun emit-aggregate (aggregate types written out)
  "WRITTEN are the aggregates of the file before this one."
  (let ((slots (loop for member in (aggregate-members aggregate)
                     collect (lisp-name (member-slot-name member)))))
    (check-distinct slots (format nil "members of ~A" (aggregate-name aggregate)))
    (format out "~%(~A ~A"
            (ecase (aggregate-kind aggregate)
              (:struct "cffi:defcstruct")
              (:union "cffi:defcunion"))
            (lisp-name (aggregate-name aggregate)))
    (loop for member in (aggregate-members aggregate)
          for slot in slots
          do (format out "~%  (:~A ~A~@[ :count ~D~])"
                     slot
                     (ffi-type (member-slot-type member) :member types
                               (format nil "member ~A of ~A" (member-slot-name member)
                                       (aggregate-name aggregate))
                               written)
                     (member-slot-count member)))
    (format out ")~%")))

(defun emit-function (prototype name types out)
  (let ((text (prototype-text prototype)))
    (format out "~%(cffi:defcfun (\"~A\" ~A) ~A~%  \"~A\""
            (prototype-name prototype)
            name
            (ffi-type (prototype-result prototype) :result types text)
            text)
    (loop for parameter in (prototype-parameters prototype)
          for parameter-name in (parameter-lisp-names prototype)
          do (format out "~%  (~A ~A)"
                     parameter-name
                     (ffi-type (parameter-type parameter) :parameter types text)))
    (format out ")~%")))

(defun emit-bindings (bindings types out)
  (let* ((version (headers-version bindings))
         (constants (bindings-constants bindings))
         (aggregates (bindings-aggregates bindings))
         (prototypes (bindings-prototypes bindings))
         (constant-names (loop for (name) in constants collect (constant-name name)))
         (aggregate-names (loop for aggregate in aggregates
                                collect (lisp-name (aggregate-name aggregate))))
         (function-names (loop for prototype in prototypes
                               collect (lisp-name (prototype-name prototype))))
         (own-names (list "sdl3-bindings" "sdl3-header-version")))
    (check-distinct constant-names "constants")
    (check-distinct aggregate-names "structs")
    (check-distinct (append own-names function-names) "functions")
    (format out ";;;; Generated by cl-stack-sdl3/generator from the headers of SDL ~A. Do not edit.~%"
            version)
    (format out ";;;; Change the generator or the vendored headers, then run~%")
    (format out ";;;; (cl-stack-sdl3.generator:write-bindings-file) and commit the result.~%")
    (format out ";;;; ~D functions, ~D constants, ~D structs. Not bound: ~D prototypes with ... or va_list.~%~%"
            (length prototypes) (length constants) (length aggregates)
            (bindings-skipped-count bindings))
    (emit-package (append own-names function-names aggregate-names constant-names) out)
    (terpri out)
    (loop for (nil . value) in constants
          for name in constant-names
          do (format out "(cl:defconstant ~A ~D)~%" name value))
    (loop for rest on aggregates
              do (emit-aggregate (first rest) types (ldiff aggregates rest) out))
    (loop for prototype in prototypes
          for name in function-names
          do (emit-function prototype name types out))
    (format out "~%(cl:defun sdl3-header-version ()~%")
    (format out "  \"The SDL version of the headers these bindings were generated from.\"~%")
    (format out "  \"~A\")~%" version)
    (format out "~%(cl:defun sdl3-bindings ()~%")
    (format out "  \"A fresh alist of C function name and binding symbol, in header order.\"~%")
    (format out "  (cl:copy-alist~%   '(")
    (loop for prototype in prototypes
          for name in function-names
          for first-p = t then nil
          do (format out "~:[~%     ~;~](\"~A\" . ~A)" first-p (prototype-name prototype) name))
    (format out ")))~%")))

(defun generate-bindings (&key (stream *standard-output*)
                            (include-directory (include-directory))
                            (headers (bound-headers)))
  "Write the text of src/bindings.lisp to STREAM for HEADERS (as BOUND-HEADERS
gives them) under SDL3/ of INCLUDE-DIRECTORY. The same headers give the same
text, with LF line ends. Nothing comes from anywhere but that directory."
  (write-string (with-standard-io-syntax
                  (multiple-value-bind (bindings types) (read-bindings include-directory headers)
                    (with-output-to-string (out)
                      (emit-bindings bindings types out))))
                stream)
  (values))

(defun write-bindings-file ()
  "Replace src/bindings.lisp by the generator's output for the vendored headers.
Returns the file. The octets are written as they are, so the line ends are LF
on every system."
  (let ((text (with-output-to-string (out) (generate-bindings :stream out)))
        (file (bindings-file)))
    (unless (every (lambda (char) (< (char-code char) 128)) text)
      (error "The generated bindings are not ASCII."))
    (with-open-file (out file :direction :output :if-exists :supersede
                              :element-type '(unsigned-byte 8))
      (write-sequence (map '(vector (unsigned-byte 8)) #'char-code text) out))
    file))
