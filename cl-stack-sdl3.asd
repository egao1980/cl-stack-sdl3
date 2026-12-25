(defsystem "cl-stack-sdl3"
  :version "3.4.22.0"
  :description "CFFI binding and native overlays for SDL3: windows, input, text input, clipboard"
  :author "Nikolai Matiushev"
  :license "MIT"
  :defsystem-depends-on ("asdf-native")
  :depends-on ("cffi")
  :serial t
  :pathname "src"
  :components ((:file "package")
               ;; $CL_STACK_SDL3_NATIVE, native/ (overlay), lib/<os>-<arch>/ (checkout).
               ;; Not optional and no :system fall-back: the binding is generated from
               ;; the headers of this SDL build, so a missing library is an error at load.
               (:native-library "SDL3" :env "CL_STACK_SDL3_NATIVE"))
  :in-order-to
  ((test-op (test-op "cl-stack-sdl3/tests")))
  ;; Overlays: lib/<os>-<arch>/ per platform, from the :native-library component.
  :properties (:cl-repo (:provides ("cl-stack-sdl3"))))

;; The contract tests of slice UI1 (.team-solve/task.md). "cl-stack-sdl3/generator"
;; is the binding generator: a development tool, loaded by the tests and by
;; whoever regenerates src/bindings.lisp, never by cl-stack-sdl3 itself.
(defsystem "cl-stack-sdl3/tests"
  :depends-on ("cl-stack-sdl3"
               "cl-stack-sdl3/generator"
               "cffi"
               "float-features"
               "bordeaux-threads"
               (:version "rove" "0.15.1")
               (:version "rove-fixtures" "0.1.2"))
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "support")
               (:file "library-test")
               (:file "bindings-test")
               (:file "events-test")
               (:file "gl-test"))
  :perform (test-op (o c)
                    (unless (symbol-call :rove :run c)
                      (error "tests failed for ~A" (component-name c)))))
