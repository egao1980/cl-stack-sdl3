(in-package #:cl-stack-sdl3)

;;; The tray: an icon in the notification area (Windows), the menu bar (macOS) or the panel
;;; (Linux, with an app indicator library), and its menu. All of it on SDL's thread.
;;;
;;; SDL has one C callback for the entries and a number for each, the token, that finds the
;;; Lisp object in a table. An entry that is removed leaves the table first, so nothing is
;;; called after that.

(defvar *trays* '()
  "The trays that are not destroyed.")

(defvar *tray-entries* (make-hash-table)
  "By token, the entries a person can select.")

(defvar *last-entry-token* 0)

(defclass tray ()
  ((pointer :initarg :pointer :accessor pointer
            :documentation "The SDL_Tray, or NIL when it is destroyed.")
   (tooltip :initarg :tooltip :accessor stored-tooltip :reader tray-tooltip
            :documentation "The tooltip, a string or NIL.")
   (menu :initform nil :accessor menu :documentation "The SDL_TrayMenu, made with the first entry.")
   (entries :initform '() :accessor entries))
  (:documentation "An icon in the system's tray: CREATE-TRAY, DESTROY-TRAY."))

(defclass tray-entry ()
  ((parent :initarg :parent :reader parent)
   (kind :initarg :kind :reader tray-entry-kind
         :documentation ":BUTTON, :CHECKBOX, :SUBMENU or :SEPARATOR.")
   (label :initarg :label :accessor stored-label :reader tray-entry-label
          :documentation "The text, or NIL for a separator.")
   ;; SDL_GetTrayEntryEnabled of 3.4.22 is always false on Windows, so it is known here
   (enabled :initarg :enabled :accessor stored-enabled :reader tray-entry-enabled-p)
   (checked :initarg :checked :accessor stored-checked
            :documentation "The state SDL told last.")
   (function :initarg :function :reader tray-entry-function
             :documentation "Called with the entry when a person selects it, or NIL.")
   (token :initform (incf *last-entry-token*) :reader token)
   (pointer :initform nil :accessor pointer
            :documentation "The SDL_TrayEntry, or NIL when it is removed.")
   (menu :initform nil :accessor menu :documentation "The SDL_TrayMenu of a submenu.")
   (entries :initform '() :accessor entries))
  (:documentation "An entry of a tray's menu: ADD-TRAY-ENTRY, REMOVE-TRAY-ENTRY."))

(defun submenu-p (thing)
  (and (typep thing 'tray-entry) (eq :submenu (tray-entry-kind thing))))

(defun checkbox-p (thing)
  (and (typep thing 'tray-entry) (eq :checkbox (tray-entry-kind thing))))

(defun selectable-p (thing)
  (and (typep thing 'tray-entry) (member (tray-entry-kind thing) '(:button :checkbox)) t))

(defun labelled-p (thing)
  (and (typep thing 'tray-entry) (not (eq :separator (tray-entry-kind thing)))))

(defun live-pointer (thing function)
  "The C object of THING, a tray or an entry, for the C function named FUNCTION."
  (or (pointer thing)
      (call-error function (etypecase thing
                             (tray "the tray is destroyed")
                             (tray-entry "the entry was removed, or its tray destroyed")))))

;;; ---- the icon ----

(defun call-with-icon (pixels width height function)
  "Call FUNCTION with an SDL_Surface of PIXELS, which lives no longer than the call."
  (check-type width (integer 1 #xffff))
  (check-type height (integer 1 #xffff))
  (let ((size (* 4 width height)))
    (unless (typep pixels `(vector (unsigned-byte 8) ,size))
      (error 'type-error :datum pixels :expected-type `(vector (unsigned-byte 8) ,size)))
    (cffi:with-foreign-object (octets :uint8 size)
      (dotimes (index size)
        (setf (cffi:mem-aref octets :uint8 index) (aref pixels index)))
      (let ((surface (check-sdl3-call
                      (cl-stack-sdl3.ffi:sdl-create-surface-from
                       width height
                       ;; R, G, B, A in memory; every overlay is little-endian
                       (cl-stack-sdl3.ffi:sdl-get-pixel-format-for-masks
                        32 #x000000ff #x0000ff00 #x00ff0000 #xff000000)
                       octets (* 4 width))
                      "SDL_CreateSurfaceFrom")))
        (unwind-protect (funcall function surface)
          (cl-stack-sdl3.ffi:sdl-destroy-surface surface))))))

(defun create-tray (pixels width height &key tooltip)
  "A new icon in the system's tray. PIXELS is a vector of octets, R G B A for each pixel (alpha
not multiplied in), row by row from the top. TOOLTIP is a string or NIL; Linux shows none.
On SDL's thread, with the subsystem :VIDEO open. CLOSE-SDL3 destroys what is left.
SDL3-CALL-ERROR when SDL cannot: on Linux \"Could not load AppIndicator libraries\" or
\"Could not load GTK libraries\" when the system does not have them. macOS brings the
program to the front."
  (check-type tooltip (or null string))
  (with-sdl3-float-traps
    (call-with-icon
     pixels width height
     (lambda (surface)
       (unless (logtest cl-stack-sdl3.ffi:+sdl-init-video+ (cl-stack-sdl3.ffi:sdl-was-init 0))
         (call-error "SDL_CreateTray" "the video subsystem is not open"))
       (cl-stack-sdl3.ffi:sdl-clear-error)
       ;; NULL for the tooltip is an access violation on Windows
       (let ((tray (make-instance 'tray
                                  :pointer (check-sdl3-call
                                            (cl-stack-sdl3.ffi:sdl-create-tray surface (or tooltip ""))
                                            "SDL_CreateTray")
                                  :tooltip tooltip)))
         (push tray *trays*)
         tray)))))

(defun set-tray-icon (tray pixels width height)
  "Give TRAY another icon, as for CREATE-TRAY. T."
  (with-sdl3-float-traps
    (let ((pointer (live-pointer tray "SDL_SetTrayIcon")))
      (call-with-icon pixels width height
                      (lambda (surface) (cl-stack-sdl3.ffi:sdl-set-tray-icon pointer surface)))))
  t)

(defun (setf tray-tooltip) (tooltip tray)
  (check-type tooltip (or null string))
  (with-sdl3-float-traps
    (cl-stack-sdl3.ffi:sdl-set-tray-tooltip (live-pointer tray "SDL_SetTrayTooltip") (or tooltip "")))
  (setf (stored-tooltip tray) tooltip))

(defun forget-entry (entry)
  "ENTRY and what is in it are gone, or about to go: SDL finds no function for them any more."
  (mapc #'forget-entry (entries entry))
  (remhash (token entry) *tray-entries*)
  (setf (pointer entry) nil
        (menu entry) nil))

(defun destroy-tray (tray)
  "Take TRAY out of the system's tray, with its menu. T when it was there, NIL when it was
destroyed before. The function of an entry may call it. After the last tray SDL queues a :QUIT
event when no window is shown (hint SDL_QUIT_ON_LAST_WINDOW_CLOSE)."
  (let ((pointer (pointer tray)))
    (when pointer
      (mapc #'forget-entry (entries tray))
      (setf (pointer tray) nil
            (menu tray) nil
            *trays* (remove tray *trays*))
      (with-sdl3-float-traps
        (cl-stack-sdl3.ffi:sdl-destroy-tray pointer))
      t)))

(defun destroy-every-tray ()
  (mapc #'destroy-tray *trays*))

;;; ---- the menu ----

(cffi:defcallback tray-entry-selected :void ((token :pointer) (pointer :pointer))
  (declare (ignore pointer))
  (let* ((entry (gethash (cffi:pointer-address token) *tray-entries*))
         (function (and entry (tray-entry-function entry))))
    (when function
      (call-from-c 'sdl3-tray-error function entry))))

(defun entry-flags (entry)
  (logior (ecase (tray-entry-kind entry)
            ((:button :separator) cl-stack-sdl3.ffi:+sdl-trayentry-button+)
            (:checkbox cl-stack-sdl3.ffi:+sdl-trayentry-checkbox+)
            (:submenu cl-stack-sdl3.ffi:+sdl-trayentry-submenu+))
          (if (stored-enabled entry) 0 cl-stack-sdl3.ffi:+sdl-trayentry-disabled+)
          (if (stored-checked entry) cl-stack-sdl3.ffi:+sdl-trayentry-checked+ 0)))

(defun parent-menu (parent)
  (or (menu parent)
      (setf (menu parent)
            (check-sdl3-call (cl-stack-sdl3.ffi:sdl-create-tray-menu (pointer parent))
                             "SDL_CreateTrayMenu"))))

(defun realise-entry (entry position)
  "Make the C object of ENTRY at POSITION in its parent's menu (-1: last), and those of the
entries in it."
  (let ((pointer (check-sdl3-call
                  (cl-stack-sdl3.ffi:sdl-insert-tray-entry-at
                   (parent-menu (parent entry)) position
                   (or (stored-label entry) (cffi:null-pointer)) (entry-flags entry))
                  "SDL_InsertTrayEntryAt")))
    (setf (pointer entry) pointer)
    (when (selectable-p entry)
      (setf (gethash (token entry) *tray-entries*) entry)
      (cl-stack-sdl3.ffi:sdl-set-tray-entry-callback
       pointer (cffi:callback tray-entry-selected) (cffi:make-pointer (token entry))))
    (when (submenu-p entry)
      (setf (menu entry) (check-sdl3-call (cl-stack-sdl3.ffi:sdl-create-tray-submenu pointer)
                                          "SDL_CreateTraySubmenu"))
      (dolist (inner (entries entry))
        (realise-entry inner -1)))))

(defun add-tray-entry (parent label &key (kind :button) checked (enabled t) function)
  "Add an entry at the end of the menu of PARENT, a tray or an entry of the kind :SUBMENU, and
return it. KIND is :BUTTON, :CHECKBOX, :SUBMENU or :SEPARATOR; LABEL is a string, NIL for a
separator. CHECKED is for a checkbox. FUNCTION, for a button or a checkbox, is called with the
entry when a person selects it: on SDL's thread, inside POLL-EVENT or WAIT-EVENT, float traps
masked; a checkbox has its new state by then. An error or a non-local exit ends the call and
nothing more: the next POLL-EVENT or WAIT-EVENT signals it as an SDL3-TRAY-ERROR."
  (check-type parent (or tray (satisfies submenu-p)))
  (check-type kind (member :button :checkbox :submenu :separator))
  (if (eq :separator kind)
      (check-type label null)
      (check-type label string))
  (unless (eq :checkbox kind)
    (check-type checked null))
  (if (member kind '(:button :checkbox))
      (check-type function (or null function symbol))
      (check-type function null))
  (live-pointer parent "SDL_InsertTrayEntryAt")
  (let ((entry (make-instance 'tray-entry :parent parent :kind kind :label label
                                          :checked (and checked t) :enabled (and enabled t)
                                          :function function)))
    (with-sdl3-float-traps
      (cl-stack-sdl3.ffi:sdl-clear-error)
      (realise-entry entry -1))
    (setf (entries parent) (append (entries parent) (list entry)))
    entry))

(defun tray-entries (parent)
  "The entries of PARENT, a tray or an entry, in the order of the menu: a fresh list."
  (copy-list (entries parent)))

(defun remove-tray-entry (entry)
  "Take ENTRY, with what is in it, out of its menu. T when it was there, else NIL. Its own
function may call it."
  (let ((pointer (pointer entry))
        (parent (parent entry)))
    (when pointer
      (forget-entry entry)
      (setf (entries parent) (remove entry (entries parent)))
      (with-sdl3-float-traps
        (cl-stack-sdl3.ffi:sdl-remove-tray-entry pointer))
      t)))

;;; ---- an entry ----

(defun (setf tray-entry-label) (label entry)
  (check-type entry (satisfies labelled-p))
  (check-type label string)
  (with-sdl3-float-traps
    (cl-stack-sdl3.ffi:sdl-set-tray-entry-label (live-pointer entry "SDL_SetTrayEntryLabel") label))
  (setf (stored-label entry) label))

(defun (setf tray-entry-function) (function entry)
  (check-type entry (satisfies selectable-p))
  (check-type function (or null function symbol))
  (setf (slot-value entry 'function) function))

(defun tray-entry-checked-p (entry)
  "T when ENTRY is a checkbox that is checked, else NIL."
  (when (and (checkbox-p entry) (pointer entry))
    (setf (stored-checked entry)
          (with-sdl3-float-traps
            (cl-stack-sdl3.ffi:sdl-get-tray-entry-checked (pointer entry)))))
  (stored-checked entry))

(defun (setf tray-entry-checked-p) (checked entry)
  (check-type entry (satisfies checkbox-p))
  (with-sdl3-float-traps
    (cl-stack-sdl3.ffi:sdl-set-tray-entry-checked
     (live-pointer entry "SDL_SetTrayEntryChecked") (and checked t)))
  (setf (stored-checked entry) (and checked t)))

(defun remake-entry (entry)
  "Take the C object of ENTRY out of its menu and make a new one in its place."
  (labels ((note-checks (entry)
             (tray-entry-checked-p entry)
             (mapc #'note-checks (entries entry))))
    (note-checks entry))
  (cl-stack-sdl3.ffi:sdl-remove-tray-entry (shiftf (pointer entry) nil))
  (realise-entry entry (position entry (entries (parent entry)))))

(defun (setf tray-entry-enabled-p) (enabled entry)
  (check-type entry (satisfies labelled-p))
  (let ((pointer (live-pointer entry "SDL_SetTrayEntryEnabled")))
    (setf (stored-enabled entry) (and enabled t))
    (with-sdl3-float-traps
      ;; on macOS SDL 3.4.22 does nothing for an entry that is no checkbox
      (if (and (uiop:os-macosx-p) (not (checkbox-p entry)))
          (remake-entry entry)
          (cl-stack-sdl3.ffi:sdl-set-tray-entry-enabled pointer (stored-enabled entry)))))
  (stored-enabled entry))

(defun click-tray-entry (entry)
  "Do what a person's selection of ENTRY, a button or a checkbox, does. T, or NIL (nothing
done) when it is disabled. For tests, and for a shortcut to the same function."
  (check-type entry (satisfies selectable-p))
  (let ((pointer (live-pointer entry "SDL_ClickTrayEntry")))
    (when (stored-enabled entry)
      (with-sdl3-float-traps
        (cl-stack-sdl3.ffi:sdl-click-tray-entry pointer))
      t)))
