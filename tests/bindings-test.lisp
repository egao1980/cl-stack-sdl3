(in-package #:cl-stack-sdl3/tests)

;;; The generated bindings against the vendored headers: what is bound, what
;;; is not (no variadic prototype), names, constants, struct layouts, and
;;; that the committed file is the generator's output.

(deftest vendored-headers-are-the-pinned-ones
  (ok (= 75 (length (directory (merge-pathnames "*.h" (system-file "vendor/sdl3/include/SDL3/")))))
      "the 75 public headers of the SDL 3.4.22 build")
  (ok (every (lambda (entry) (probe-file (header-file (if (consp entry) (first entry) entry))))
             *bound-headers*)
      "every bound header is vendored")
  (ok (probe-file (system-file "vendor/sdl3/ORIGIN")) "the origin travels with the headers")
  (ok (equal *bound-headers* (gen:bound-headers))
      "the generator binds the headers of the contract, in its order")
  (let ((prototypes (header-prototypes)))
    (ok (= 322 (length prototypes))
        "314 functions of the headers bound whole, five of SDL_stdinc.h and three for an icon")
    (ok (= 10 (length (c-names-of-kind :variadic))) "10 of them are variadic")
    (ok (= 2 (length (c-names-of-kind :va-list))) "2 take a va_list")
    (ok (= 310 (length (fixed-c-names))))
    (ok (= 322 (length (remove-duplicates (mapcar #'car prototypes) :test #'string=)))
        "no name is declared twice")
    (ok (equal '("SDL_malloc" "SDL_free" "SDL_StepUTF8" "SDL_StepBackUTF8" "SDL_UCS4ToUTF8"
                 "SDL_OutOfMemory")
               (subseq (fixed-c-names) 0 6))
        "header order: the five of SDL_stdinc.h, then SDL_error.h")
    (ok (equal "SDL_UpdateTrays" (first (last (fixed-c-names)))))
    (ok (eq :variadic (cdr (assoc "SDL_Log" prototypes :test #'string=))))
    (ok (eq :variadic (cdr (assoc "SDL_SetError" prototypes :test #'string=))))
    (ok (eq :variadic (cdr (assoc "SDL_LogMessage" prototypes :test #'string=)))
        "a variadic prototype that runs over several lines")
    (ok (eq :va-list (cdr (assoc "SDL_SetErrorV" prototypes :test #'string=))))
    (ok (eq :va-list (cdr (assoc "SDL_LogMessageV" prototypes :test #'string=))))
    (ok (eq :fixed (cdr (assoc "SDL_CreateWindow" prototypes :test #'string=))))
    (ok (eq :fixed (cdr (assoc "SDL_CreateAnimatedCursor" prototypes :test #'string=)))
        "a fixed prototype that runs over several lines")))

(deftest no-variadic-prototype-is-bound
  (let ((bound (bound-c-names))
        (sources (mapcar #'uiop:read-file-string (source-files))))
    (ok (consp bound))
    (ok (probe-file (system-file "src/bindings.lisp")) "the generated file is committed")
    (ok (= 12 (length (unbound-c-names))))
    (dolist (name (unbound-c-names))
      (ok (not (member name bound :test #'string=))
          (format nil "~A is variadic or takes a va_list: not in (sdl3-bindings)" name))
      (ok (notany (lambda (text) (search (quoted name) text)) sources)
          (format nil "~A: no source file under src/ names it" name)))
    (dolist (name '("SDL-LOG" "SDL-SET-ERROR" "SDL-SET-ERROR-V" "SDL-LOG-MESSAGE" "SDL-LOG-MESSAGE-V"
                    "SDL-LOG-INFO"))
      (ok (null (ffi-symbol name)) (format nil "cl-stack-sdl3.ffi exports no ~A" name)))
    (dolist (name '("SDL-SNPRINTF" "SDL-STRLEN" "SDL-CALLOC" "SDL-CREATE-RENDERER" "SDL-OPEN-AUDIO-DEVICE"
                    "SDL-RECT-EMPTY"))
      (ok (null (ffi-symbol name))
          (format nil "~A is outside the bound headers, or an inline function: not bound" name)))))

(deftest every-fixed-prototype-is-bound-and-resolves
  (let ((bindings (ffi:sdl3-bindings)))
    (ok (equal (fixed-c-names) (mapcar #'car bindings))
        "(sdl3-bindings) lists exactly the fixed-arity prototypes, in header order")
    (ok (every (lambda (binding)
                 (let ((symbol (cdr binding)))
                   (and (symbolp symbol)
                        (eq symbol (ffi-symbol (symbol-name symbol)))
                        (fboundp symbol))))
               bindings)
        "each is an exported function of cl-stack-sdl3.ffi")
    (let ((unresolved (remove-if #'cffi:foreign-symbol-pointer (mapcar #'car bindings))))
      (ok (null unresolved)
          (format nil "each resolves in the loaded library~@[; missing: ~{~A~^ ~}~]" unresolved)))
    (ok (not (eq bindings (ffi:sdl3-bindings))) "a fresh list each call")))

(deftest ffi-exports-are-all-accounted-for
  (let ((generated (mapcar #'cdr (ffi:sdl3-bindings)))
        (stray '()))
    (do-external-symbols (symbol '#:cl-stack-sdl3.ffi)
      (when (and (fboundp symbol)
                 (not (member symbol generated))
                 (not (member symbol '(ffi:sdl3-bindings ffi:sdl3-header-version))))
        (push symbol stray)))
    (ok (null stray)
        (format nil "every exported function is a binding listed in (sdl3-bindings)~@[; stray: ~{~A~^ ~}~]" stray))))

(defun sdl-names-called-by-name (text)
  "The SDL names that the Lisp source TEXT gives CFFI itself, past the generated bindings."
  (loop for operator in '("foreign-funcall" "foreign-symbol-pointer" "defcfun")
        nconc (loop for start = (search operator text) then (search operator text :start2 (1+ start))
                    while start
                    for name = (position-if-not (lambda (char)
                                                  (find char '(#\Space #\Newline #\Return #\Tab #\()))
                                                text :start (+ start (length operator)))
                    when (and name (eql name (search "\"SDL_" text :start2 name)))
                      collect (subseq text (1+ name) (position #\" text :start (1+ name))))))

(deftest every-sdl-call-goes-through-the-generated-package
  (ok (equal '("SDL_Quit" "SDL_Init")
             (sdl-names-called-by-name
              "(foreign-funcall \"SDL_Quit\" :void) (foreign-funcall \"puts\") (defcfun (\"SDL_Init\" f) :int)"))
      "the search finds one")
  (dolist (file (remove "bindings" (source-files) :key #'pathname-name :test #'string=))
    (ok (null (sdl-names-called-by-name (uiop:read-file-string file)))
        (format nil "~A calls no SDL function by its C name" (file-namestring file)))))

(deftest lisp-names-follow-the-rule
  (let ((bindings (ffi:sdl3-bindings)))
    (loop for (c-name lisp-name)
            in '(("SDL_Init" "SDL-INIT")
                 ("SDL_malloc" "SDL-MALLOC")
                 ("SDL_CreateWindow" "SDL-CREATE-WINDOW")
                 ("SDL_GL_CreateContext" "SDL-GL-CREATE-CONTEXT")
                 ("SDL_GL_GetProcAddress" "SDL-GL-GET-PROC-ADDRESS")
                 ("SDL_EGL_GetCurrentDisplay" "SDL-EGL-GET-CURRENT-DISPLAY")
                 ("SDL_GetTicksNS" "SDL-GET-TICKS-NS")
                 ("SDL_GetWindowID" "SDL-GET-WINDOW-ID")
                 ("SDL_GetWindowFromID" "SDL-GET-WINDOW-FROM-ID")
                 ("SDL_GetWindowICCProfile" "SDL-GET-WINDOW-ICC-PROFILE")
                 ("SDL_GetWindowSurfaceVSync" "SDL-GET-WINDOW-SURFACE-V-SYNC")
                 ("SDL_GetKeyboardNameForID" "SDL-GET-KEYBOARD-NAME-FOR-ID")
                 ("SDL_HasRectIntersectionFloat" "SDL-HAS-RECT-INTERSECTION-FLOAT")
                 ("SDL_Vulkan_CreateSurface" "SDL-VULKAN-CREATE-SURFACE")
                 ("SDL_Vulkan_GetVkGetInstanceProcAddr" "SDL-VULKAN-GET-VK-GET-INSTANCE-PROC-ADDR")
                 ("SDL_Metal_CreateView" "SDL-METAL-CREATE-VIEW")
                 ("SDL_PushEvent" "SDL-PUSH-EVENT"))
          for symbol = (cdr (assoc c-name bindings :test #'string=))
          do (ok (and symbol (string= lisp-name (symbol-name symbol)))
                 (format nil "~A is ~A" c-name lisp-name)))))

(deftest constants-match-the-header
  (loop for (name value)
          in '(;; integer macros
               ("+SDL-INIT-AUDIO+" #x10) ("+SDL-INIT-VIDEO+" #x20) ("+SDL-INIT-EVENTS+" #x4000)
               ("+SDL-INIT-CAMERA+" #x10000)
               ("+SDL-MAJOR-VERSION+" 3) ("+SDL-MINOR-VERSION+" 4) ("+SDL-MICRO-VERSION+" 22)
               ;; SDL_UINT64_C(...): window flags are 64-bit
               ("+SDL-WINDOW-FULLSCREEN+" #x1) ("+SDL-WINDOW-OPENGL+" #x2) ("+SDL-WINDOW-HIDDEN+" #x8)
               ("+SDL-WINDOW-RESIZABLE+" #x20) ("+SDL-WINDOW-HIGH-PIXEL-DENSITY+" #x2000)
               ("+SDL-WINDOW-VULKAN+" #x10000000) ("+SDL-WINDOW-METAL+" #x20000000)
               ("+SDL-WINDOW-NOT-FOCUSABLE+" #x80000000)
               ;; suffixes, signs, parentheses, shifts, ors of earlier constants
               ("+SDL-WINDOWPOS-CENTERED-MASK+" #x2FFF0000) ("+SDL-WINDOWPOS-UNDEFINED-MASK+" #x1FFF0000)
               ("+SDL-WINDOW-SURFACE-VSYNC-ADAPTIVE+" -1) ("+SDL-WINDOW-SURFACE-VSYNC-DISABLED+" 0)
               ("+SDL-NS-PER-SECOND+" 1000000000) ("+SDL-MS-PER-SECOND+" 1000)
               ("+SDLK-SCANCODE-MASK+" #x40000000) ("+SDLK-EXTENDED-MASK+" #x20000000)
               ("+SDLK-RETURN+" #x0D) ("+SDLK-ESCAPE+" #x1B) ("+SDLK-A+" #x61) ("+SDLK-SPACE+" #x20)
               ("+SDLK-LHYPER+" #x20000006)
               ("+SDL-KMOD-LSHIFT+" #x1) ("+SDL-KMOD-RSHIFT+" #x2) ("+SDL-KMOD-SHIFT+" #x3)
               ("+SDL-KMOD-CTRL+" #xC0) ("+SDL-KMOD-ALT+" #x300) ("+SDL-KMOD-GUI+" #xC00)
               ("+SDL-BUTTON-LEFT+" 1) ("+SDL-BUTTON-RIGHT+" 3) ("+SDL-BUTTON-X2+" 5)
               ("+SDL-GL-CONTEXT-PROFILE-CORE+" 1) ("+SDL-GL-CONTEXT-PROFILE-ES+" 4)
               ;; enum members: counted, given, and named after another member
               ("+SDL-EVENT-FIRST+" 0) ("+SDL-EVENT-QUIT+" #x100) ("+SDL-EVENT-TERMINATING+" #x101)
               ("+SDL-EVENT-WINDOW-SHOWN+" #x202) ("+SDL-EVENT-WINDOW-RESIZED+" #x206)
               ("+SDL-EVENT-WINDOW-CLOSE-REQUESTED+" #x210) ("+SDL-EVENT-WINDOW-HDR-STATE-CHANGED+" #x21A)
               ("+SDL-EVENT-WINDOW-FIRST+" #x202) ("+SDL-EVENT-WINDOW-LAST+" #x21A)
               ("+SDL-EVENT-KEY-DOWN+" #x300) ("+SDL-EVENT-KEY-UP+" #x301)
               ("+SDL-EVENT-TEXT-EDITING+" #x302) ("+SDL-EVENT-TEXT-INPUT+" #x303)
               ("+SDL-EVENT-MOUSE-MOTION+" #x400) ("+SDL-EVENT-MOUSE-BUTTON-DOWN+" #x401)
               ("+SDL-EVENT-MOUSE-BUTTON-UP+" #x402) ("+SDL-EVENT-MOUSE-WHEEL+" #x403)
               ("+SDL-EVENT-CLIPBOARD-UPDATE+" #x900) ("+SDL-EVENT-USER+" #x8000)
               ("+SDL-EVENT-LAST+" #xFFFF) ("+SDL-EVENT-ENUM-PADDING+" #x7FFFFFFF)
               ("+SDL-GL-RED-SIZE+" 0) ("+SDL-GL-DOUBLEBUFFER+" 5) ("+SDL-GL-DEPTH-SIZE+" 6)
               ("+SDL-GL-CONTEXT-MAJOR-VERSION+" 17) ("+SDL-GL-CONTEXT-MINOR-VERSION+" 18)
               ("+SDL-GL-CONTEXT-PROFILE-MASK+" 20) ("+SDL-GL-EGL-PLATFORM+" 27)
               ("+SDL-PROGRESS-STATE-INVALID+" -1) ("+SDL-PROGRESS-STATE-NONE+" 0)
               ("+SDL-SCANCODE-UNKNOWN+" 0) ("+SDL-SCANCODE-A+" 4) ("+SDL-SCANCODE-RETURN+" 40)
               ("+SDL-SCANCODE-COUNT+" 512)
               ("+SDL-SYSTEM-CURSOR-DEFAULT+" 0) ("+SDL-SYSTEM-CURSOR-TEXT+" 1) ("+SDL-SYSTEM-CURSOR-POINTER+" 11)
               ("+SDL-MOUSEWHEEL-FLIPPED+" 1) ("+SDL-HINT-OVERRIDE+" 2)
               ("+SDL-LOG-PRIORITY-CRITICAL+" 7) ("+SDL-PROPERTY-TYPE-BOOLEAN+" 5)
               ("+SDL-FILEDIALOG-OPENFOLDER+" 2) ("+SDL-TEXTINPUT-TYPE-NUMBER+" 6))
        for symbol = (ffi-symbol name)
        do (ok (and symbol (constantp symbol) (eql value (symbol-value symbol)))
               (format nil "~A is ~D" name value)))
  (dolist (name '("+SDL-BUTTON-LMASK+" "+SDL-BUTTON-MASK+" "+SDL-WINDOWPOS-CENTERED+" "+SDL-VERSION+"
                  "+SDL-HINT-VIDEO-DRIVER+" "+SDL-PROP-WINDOW-WIN32-HWND-POINTER+" "+SDL-EVENTS-H-+"
                  "+SDL-PIXELFORMAT-RGBA8888+" "+SDL-FLT-EPSILON+"))
    (ok (null (ffi-symbol name))
        (format nil "~A is a function-like or string macro, or outside the bound headers: no constant" name)))
  (let ((constants 0) (not-integers '()))
    (do-external-symbols (symbol '#:cl-stack-sdl3.ffi)
      (when (and (boundp symbol) (constantp symbol))
        (incf constants)
        (unless (integerp (symbol-value symbol))
          (push symbol not-integers))))
    (ok (> constants 800) "enum members and integer macros of the bound headers")
    (ok (null not-integers) "every constant is an integer")))

(deftest struct-layouts-are-the-c-layouts
  (ok (= 128 (cffi:foreign-type-size '(:union ffi:sdl-event))) "SDL_Event is 128 bytes")
  (ok (= 8 (cffi:foreign-type-alignment '(:union ffi:sdl-event))))
  (loop for member in '(:type :common :window :key :text :motion :button :wheel :quit :user :padding)
        do (ok (zerop (cffi:foreign-slot-offset '(:union ffi:sdl-event) member))
               (format nil "the union has the member ~S" member)))
  ;; (struct size (slot offset)...), worked out from the header for a 64-bit
  ;; ABI with natural alignment: no compiler involved.
  (loop for (name size . slots)
          in '(("SDL-POINT" 8 (:x 0) (:y 4))
               ("SDL-F-POINT" 8 (:x 0) (:y 4))
               ("SDL-RECT" 16 (:x 0) (:y 4) (:w 8) (:h 12))
               ("SDL-F-RECT" 16 (:x 0) (:y 4) (:w 8) (:h 12))
               ("SDL-DISPLAY-MODE" 40 (:display-id 0) (:format 4) (:w 8) (:h 12) (:pixel-density 16)
                (:refresh-rate 20) (:refresh-rate-numerator 24) (:refresh-rate-denominator 28)
                (:internal 32))
               ("SDL-DIALOG-FILE-FILTER" 16 (:name 0) (:pattern 8))
               ("SDL-CURSOR-FRAME-INFO" 16 (:surface 0) (:duration 8))
               ("SDL-COMMON-EVENT" 16 (:type 0) (:reserved 4) (:timestamp 8))
               ("SDL-QUIT-EVENT" 16 (:type 0) (:reserved 4) (:timestamp 8))
               ("SDL-WINDOW-EVENT" 32 (:type 0) (:timestamp 8) (:window-id 16) (:data1 20) (:data2 24))
               ("SDL-KEYBOARD-EVENT" 40 (:type 0) (:reserved 4) (:timestamp 8) (:window-id 16)
                (:which 20) (:scancode 24) (:key 28) (:mod 32) (:raw 34) (:down 36) (:repeat 37))
               ("SDL-TEXT-EDITING-EVENT" 40 (:window-id 16) (:text 24) (:start 32) (:length 36))
               ("SDL-TEXT-EDITING-CANDIDATES-EVENT" 48 (:window-id 16) (:candidates 24)
                (:num-candidates 32) (:selected-candidate 36) (:horizontal 40) (:padding1 41)
                (:padding3 43))
               ("SDL-TEXT-INPUT-EVENT" 32 (:window-id 16) (:text 24))
               ("SDL-MOUSE-MOTION-EVENT" 48 (:window-id 16) (:which 20) (:state 24) (:x 28) (:y 32)
                (:xrel 36) (:yrel 40))
               ("SDL-MOUSE-BUTTON-EVENT" 40 (:window-id 16) (:which 20) (:button 24) (:down 25)
                (:clicks 26) (:padding 27) (:x 28) (:y 32))
               ("SDL-MOUSE-WHEEL-EVENT" 56 (:window-id 16) (:which 20) (:x 24) (:y 28) (:direction 32)
                (:mouse-x 36) (:mouse-y 40) (:integer-x 44) (:integer-y 48))
               ("SDL-USER-EVENT" 40 (:type 0) (:window-id 16) (:code 20) (:data1 24) (:data2 32))
               ;; types from headers that are not bound: SDL_TouchID and
               ;; SDL_FingerID are Uint64, SDL_PenInputFlags is Uint32
               ("SDL-TOUCH-FINGER-EVENT" 56 (:touch-id 16) (:finger-id 24) (:x 32) (:y 36) (:dx 40)
                (:dy 44) (:pressure 48) (:window-id 52))
               ("SDL-PEN-AXIS-EVENT" 48 (:window-id 16) (:which 20) (:pen-state 24) (:x 28) (:y 32)
                (:axis 36) (:value 40) (:device-type 44))
               ;; an array member
               ("SDL-GAMEPAD-SENSOR-EVENT" 48 (:which 16) (:sensor 20) (:data 24) (:sensor-timestamp 40))
               ("SDL-CLIPBOARD-EVENT" 32 (:owner 16) (:num-mime-types 20) (:mime-types 24)))
        for symbol = (ffi-symbol name)
        do (ok symbol (format nil "~A is exported" name))
           (when symbol
             (let ((type (list :struct symbol)))
               (ok (= size (cffi:foreign-type-size type)) (format nil "~A is ~D bytes" name size))
               (loop for (slot offset) in slots
                     do (ok (= offset (cffi:foreign-slot-offset type slot))
                            (format nil "~A ~S is at ~D" name slot offset)))))))

(deftest struct-slots-read-as-lisp-values
  (cffi:with-foreign-object (event '(:struct ffi:sdl-keyboard-event))
    (dotimes (index 40)
      (setf (cffi:mem-aref event :uint8 index) 0))
    (set-slots event '(:struct ffi:sdl-keyboard-event)
               :timestamp (1- (expt 2 64)) :mod #xFFFF :down t :repeat nil)
    (ok (eql (1- (expt 2 64)) (cffi:foreign-slot-value event '(:struct ffi:sdl-keyboard-event) :timestamp))
        "Uint64 is unsigned")
    (ok (eql #xFFFF (cffi:foreign-slot-value event '(:struct ffi:sdl-keyboard-event) :mod))
        "Uint16 is unsigned")
    (ok (eq t (cffi:foreign-slot-value event '(:struct ffi:sdl-keyboard-event) :down))
        "a C bool member reads as T")
    (ok (eq nil (cffi:foreign-slot-value event '(:struct ffi:sdl-keyboard-event) :repeat))
        "or NIL")
    (ok (= 1 (cffi:mem-aref event :uint8 36)) "and is one byte")
    (ok (= 0 (cffi:mem-aref event :uint8 37))))
  (cffi:with-foreign-object (event '(:struct ffi:sdl-text-input-event))
    (set-slots event '(:struct ffi:sdl-text-input-event) :text (cffi:make-pointer 4660))
    (let ((text (cffi:foreign-slot-value event '(:struct ffi:sdl-text-input-event) :text)))
      (ok (and (cffi:pointerp text) (= 4660 (cffi:pointer-address text)))
          "a pointer member, const char * included, is a pointer")))
  (cffi:with-foreign-object (event '(:struct ffi:sdl-mouse-motion-event))
    (set-slots event '(:struct ffi:sdl-mouse-motion-event) :x 10.5 :xrel -1.5)
    (ok (eql 10.5 (cffi:foreign-slot-value event '(:struct ffi:sdl-mouse-motion-event) :x)))
    (ok (eql -1.5 (cffi:foreign-slot-value event '(:struct ffi:sdl-mouse-motion-event) :xrel)))))

(deftest committed-bindings-are-what-the-generator-writes
  (ok (uiop:pathname-equal (system-file "src/bindings.lisp") (gen:bindings-file)))
  (ok (uiop:pathname-equal (system-file "vendor/sdl3/include/") (gen:include-directory)))
  (let ((generated (with-output-to-string (out) (gen:generate-bindings :stream out)))
        (committed (uiop:read-file-string (gen:bindings-file) :external-format :utf-8)))
    (ok (plusp (length generated)))
    (ok (string= generated committed)
        "src/bindings.lisp is byte for byte the generator's output for the vendored headers")
    (ok (not (find #\Return committed)) "the generated file has LF line ends")
    (ok (string= generated (with-output-to-string (out) (gen:generate-bindings :stream out)))
        "the generator is deterministic")
    (ok (every (lambda (name) (search (quoted name) generated)) (fixed-c-names))
        "every bound C function is named by a string literal")
    (ok (notany (lambda (name) (search (quoted name) generated)) (unbound-c-names))
        "and no variadic one")
    (ok (search (quoted "3.4.22") generated) "the header version is recorded")))

(defparameter *probe-headers*
  '(("SDL_version.h"
     "#define SDL_MAJOR_VERSION   9"
     "#define SDL_MINOR_VERSION   8"
     "#define SDL_MICRO_VERSION   7")
    ("SDL_probe.h"
     "/* extern SDL_DECLSPEC int SDLCALL SDL_ProbeInComment(void); */"
     "typedef struct SDL_Probe SDL_Probe;"
     "typedef enum SDL_ProbeKind"
     "{"
     "    SDL_PROBE_KIND_ONE = 4,  /**< a comment */"
     "    SDL_PROBE_KIND_TWO"
     "} SDL_ProbeKind;"
     "typedef struct SDL_ProbePair"
     "{"
     "    int first;"
     "    float second;"
     "} SDL_ProbePair;"
     "#define SDL_PROBE_FLAG   SDL_UINT64_C(0x0000000100000000)"
     "#define SDL_PROBE_NAME   \"probe\""
     "#define SDL_PROBE_MASK(X)  (1u << (X))"
     "extern SDL_DECLSPEC int SDLCALL SDL_ProbeFixed(SDL_Probe *probe, const char *name);"
     "extern SDL_DECLSPEC void SDLCALL SDL_ProbeVariadic(SDL_Probe *probe, SDL_PRINTF_FORMAT_STRING const char *fmt, ...) SDL_PRINTF_VARARG_FUNC(2);"
     "extern SDL_DECLSPEC void SDLCALL SDL_ProbeSpread(SDL_Probe *probe,"
     "                                             SDL_PRINTF_FORMAT_STRING const char *fmt,"
     "                                             ...) SDL_PRINTF_VARARG_FUNC(2);"
     "extern SDL_DECLSPEC void SDLCALL SDL_ProbeList(SDL_Probe *probe, SDL_PRINTF_FORMAT_STRING const char *fmt, va_list ap) SDL_PRINTF_VARARG_FUNCV(2);"
     "extern SDL_DECLSPEC bool SDLCALL SDL_ProbeKindOf(SDL_ProbeKind kind,"
     "                                              const SDL_ProbePair *pair);"))
  "An include directory the generator has never seen: its rules decide, not a list of names.")

(deftest generator-skips-variadics-by-rule-not-by-list
  (call-with-include-directory
   *probe-headers*
   (lambda (directory)
     (let ((generated (with-output-to-string (out)
                        (gen:generate-bindings :stream out :include-directory directory
                                               :headers '("SDL_version.h" "SDL_probe.h")))))
       (ok (search (quoted "SDL_ProbeFixed") generated) "a fixed-arity prototype is bound")
       (ok (search (quoted "SDL_ProbeKindOf") generated) "one that runs over two lines too")
       (ok (not (search "SDL_ProbeVariadic" generated)) "the variadic prototype is not")
       (ok (not (search "SDL_ProbeSpread" generated)) "nor one whose ellipsis is on a later line")
       (ok (not (search "SDL_ProbeList" generated)) "nor one that takes a va_list")
       (ok (not (search "SDL_ProbeInComment" generated)) "a prototype in a comment is no prototype")
       (ok (search "sdl-probe-fixed" generated :test #'char-equal))
       (ok (search "sdl-probe-kind-of" generated :test #'char-equal))
       (ok (search "+sdl-probe-flag+" generated :test #'char-equal) "an integer macro becomes a constant")
       (ok (search "4294967296" generated) "with its 64-bit value")
       (ok (search "+sdl-probe-kind-one+" generated :test #'char-equal) "an enum member becomes a constant")
       (ok (search "+sdl-probe-kind-two+" generated :test #'char-equal))
       (ok (not (search "+sdl-probe-name+" generated :test #'char-equal)) "a string macro does not")
       (ok (not (search "+sdl-probe-mask+" generated :test #'char-equal)) "nor a function-like macro")
       (ok (search "sdl-probe-pair" generated :test #'char-equal) "a struct with members is defined")
       (ok (search (quoted "9.8.7") generated) "the version of these headers is recorded")
       (ok (not (search (quoted "SDL_CreateWindow") generated))
           "nothing comes from anywhere but the given directory")))))

(deftest generator-takes-only-the-named-functions-of-a-partial-header
  (call-with-include-directory
   *probe-headers*
   (lambda (directory)
     (let ((generated (with-output-to-string (out)
                        (gen:generate-bindings :stream out :include-directory directory
                                               :headers '("SDL_version.h"
                                                          ("SDL_probe.h" "SDL_ProbeFixed"))))))
       (ok (search (quoted "SDL_ProbeFixed") generated) "the named function is bound")
       (ok (not (search "SDL_ProbeKindOf" generated)) "another function of that header is not")
       (ok (not (search "+sdl-probe-flag+" generated :test #'char-equal)) "nor its macros")
       (ok (not (search "+sdl-probe-kind-one+" generated :test #'char-equal)) "nor its enum members")
       (ok (not (search "sdl-probe-pair" generated :test #'char-equal)) "nor its structs")
       (ok (search (quoted "9.8.7") generated))))))

(defun generate-from-lines (lines)
  "What the generator writes for a header of LINES, or the text of its error as a
second value."
  (call-with-include-directory
   (list (first *probe-headers*) (cons "SDL_lines.h" lines))
   (lambda (directory)
     (handler-case
         (with-output-to-string (out)
           (gen:generate-bindings :stream out :include-directory directory
                                  :headers '("SDL_version.h" "SDL_lines.h")))
       (error (condition)
         (values nil (princ-to-string condition)))))))

(deftest-parametrize generator-refuses-what-it-would-get-wrong
    ((named lines)
     :ids ("stray-token-before-extern-c" "macro-that-opens-extern-c"
           "ellipsis-of-a-callback" "va-list-of-a-callback"
           "enum-member-above-int" "enum-member-counted-above-int" "enum-member-below-int"
           "int-shifted-out-of-range" "literal-above-64-bits" "shift-above-64-bits")
     ("SDL_STRAY_MACRO"
      '("typedef unsigned int Uint32;" "SDL_STRAY_MACRO" "extern \"C\" {" "#define SDL_AFTER 7"
        "extern SDL_DECLSPEC int SDLCALL SDL_A(void);" "}"))
     ("SDL_BEGIN"
      '("SDL_BEGIN {" "extern SDL_DECLSPEC int SDLCALL SDL_A(void);" "}"))
     ("SDL_F"
      '("typedef struct SDL_W SDL_W;"
        "extern SDL_DECLSPEC int SDLCALL SDL_F(SDL_W *w, void (SDLCALL *cb)(void *u, ...), void *u);"))
     ("SDL_G"
      '("extern SDL_DECLSPEC int SDLCALL SDL_G(void (SDLCALL *cb)(void *u, va_list ap));"))
     ("SDL_E_BIG" '("typedef enum { SDL_E_BIG = 0x80000000, SDL_E_AFTER } SDL_E;"))
     ("SDL_E_AFTER" '("typedef enum { SDL_E_MOST = 0x7FFFFFFF, SDL_E_AFTER } SDL_E;"))
     ("SDL_E_LOW" '("typedef enum { SDL_E_LOW = -2147483649 } SDL_E;"))
     ("SDL_SHIFT31" '("#define SDL_SHIFT31 (1 << 31)"))
     ("SDL_TOOBIG" '("#define SDL_TOOBIG 0x1FFFFFFFFFFFFFFFFull"))
     ("SDL_FAR" '("#define SDL_FAR (0xFFull << 60)")))
  (multiple-value-bind (generated message) (generate-from-lines lines)
    (ok (null generated) "the generator writes nothing")
    (ok (search named message) "its error names the declaration")))

(deftest generator-takes-what-is-in-range
  (let ((generated (generate-from-lines
                    '("typedef unsigned int Uint32;"
                      "extern \"C\" {"
                      "typedef enum { SDL_E_LEAST = -2147483648, SDL_E_MOST = 0x7FFFFFFF } SDL_E;"
                      "#define SDL_HIGH_BIT (1u << 31)"
                      "#define SDL_ALL_BITS SDL_UINT64_C(0xFFFFFFFFFFFFFFFF)"
                      "extern SDL_DECLSPEC int SDLCALL SDL_H(void (SDLCALL *cb)(void *u, int n), void *u);"
                      "extern SDL_DECLSPEC int SDLCALL SDL_I(void (SDLCALL *cb)(void *u, ...), ...);"
                      "}"))))
    (ok (stringp generated))
    (dolist (value '("-2147483648" "2147483647" "2147483648" "18446744073709551615"))
      (ok (search value generated) value))
    (ok (search (quoted "SDL_H") generated) "a callback parameter is no reason to skip a prototype")
    (ok (search "(cb :pointer)" generated :test #'char-equal))
    (ok (not (search (quoted "SDL_I") generated)) "a prototype with its own ... is skipped")))
