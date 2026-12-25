;;; Export list fixed by the contract (.team-solve/task.md, "The generator").

(defpackage #:cl-stack-sdl3.generator
  (:use #:cl)
  (:documentation "Writes src/bindings.lisp from the vendored SDL3 headers. A development tool: cl-stack-sdl3 does not load it.")
  (:export #:include-directory
           #:bindings-file
           #:bound-headers
           #:generate-bindings
           #:write-bindings-file))
