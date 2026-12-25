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
  ;; Overlays: lib/<os>-<arch>/ per platform, from the :native-library component.
  :properties (:cl-repo (:provides ("cl-stack-sdl3"))))
