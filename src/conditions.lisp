(in-package #:cl-stack-sdl3)

;;; Conditions of the binding (CLHS 9). Restarts are established where the
;;; condition is signalled: LOAD-SDL3-LIBRARY and CHECK-SDL3-VERSION. RETRY is
;;; only a restart name: CL has none, so the package exports the symbol.

(define-condition sdl3-error (error)
  ()
  (:documentation "The root of the errors cl-stack-sdl3 signals."))

(define-condition sdl3-library-not-found (sdl3-error)
  ((platform :initarg :platform :reader sdl3-library-not-found-platform
             :documentation "The overlay pair of this image, such as \"windows-amd64\".")
   (overlay :initarg :overlay :reader sdl3-library-not-found-overlay
            :documentation "The overlay directory of this platform, such as \"lib/windows-amd64/\".")
   (tried :initarg :tried :reader sdl3-library-not-found-tried
          :documentation "The pathnames that were looked for, in search order."))
  (:documentation "No SDL3 library file where the search looked. Restarts: USE-VALUE (a library file to load), RETRY (search again), CONTINUE (go on without the library).")
  (:report (lambda (condition stream)
             (format stream "The SDL3 library of system cl-stack-sdl3 was not found for platform ~A (overlay ~A).~%Files tried:~{~%  ~A~}"
                     (sdl3-library-not-found-platform condition)
                     (sdl3-library-not-found-overlay condition)
                     (mapcar #'uiop:native-namestring
                             (sdl3-library-not-found-tried condition))))))

(define-condition sdl3-library-already-loaded (sdl3-error)
  ((loaded :initarg :loaded :reader sdl3-library-already-loaded-loaded)
   (requested :initarg :requested :reader sdl3-library-already-loaded-requested))
  (:documentation "A second, different SDL3 library file was asked for. One image holds one SDL library.")
  (:report (lambda (condition stream)
             (format stream "The SDL3 library ~A is loaded: system cl-stack-sdl3 cannot also load ~A."
                     (uiop:native-namestring (sdl3-library-already-loaded-loaded condition))
                     (uiop:native-namestring (sdl3-library-already-loaded-requested condition))))))

(define-condition sdl3-version-mismatch (sdl3-error)
  ((expected :initarg :expected :reader sdl3-version-mismatch-expected
             :documentation "The version asked for: by default the version of the headers.")
   (actual :initarg :actual :reader sdl3-version-mismatch-actual
           :documentation "The version of the loaded library."))
  (:documentation "The loaded SDL3 library is not the version asked for. Restart: CONTINUE (use the loaded library).")
  (:report (lambda (condition stream)
             (format stream "The loaded SDL3 library is version ~A, and version ~A was expected."
                     (sdl3-version-mismatch-actual condition)
                     (sdl3-version-mismatch-expected condition)))))

(define-condition sdl3-call-error (sdl3-error)
  ((function :initarg :function :reader sdl3-call-error-function
             :documentation "The C name of the function that failed, such as \"SDL_Init\".")
   (message :initarg :message :reader sdl3-call-error-message
            :documentation "The text of SDL_GetError right after the call, or \"no message from SDL\" when it was empty."))
  (:documentation "A call into SDL failed, or one into Windows: START-TEXT-INPUT and STOP-TEXT-INPUT
call SetInputScope, and the message is its HRESULT then.")
  (:report (lambda (condition stream)
             (format stream "~A failed: ~A"
                     (sdl3-call-error-function condition)
                     (sdl3-call-error-message condition)))))

(define-condition sdl3-event-watch-error (sdl3-error)
  ((cause :initarg :cause :reader sdl3-event-watch-error-cause
          :documentation "The condition the watch signalled, or NIL when it tried to leave by a non-local exit.")
   (others :initform 0 :accessor event-watch-error-others :reader sdl3-event-watch-error-others
           :documentation "How many calls of a watch failed after this one, before it was signalled."))
  (:documentation "The function of an event watch failed. It is not signalled there, inside SDL's
call, but by the next POLL-EVENT or WAIT-EVENT, before that takes an event. Restart: CONTINUE
(go on and take the event).")
  (:report (lambda (condition stream)
             (format stream "An event watch ~:[tried to leave SDL's call by a non-local exit~;failed: ~:*~A~]~
                             ~[~:;~:* (and ~D more time~:P after that)~]"
                     (sdl3-event-watch-error-cause condition)
                     (sdl3-event-watch-error-others condition)))))
