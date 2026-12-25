(in-package #:cl-stack-sdl3.generator)

;;; Reading the SDL headers. Comments go first, by a scanner that knows string
;;; and character literals. What is left becomes one ordered list of items per
;;; header: a DEFINE per #define line, and a list of tokens per declaration.
;;; Other preprocessor lines are dropped, so both branches of an #if are read
;;; and #include is not followed.
;;;
;;; The items are read twice. Every header of the include directory gives the
;;; names of its types (NOTE-TYPES), and what cannot be read there is not a
;;; type. A bound header also gives prototypes, constants and structs
;;; (READ-BOUND-HEADER), and there what cannot be read is an error.
;;;
;;; Nothing here names a function of the headers: a prototype is skipped when
;;; its parameters hold "..." or a va_list, and for no other reason.

(defstruct (c-type (:constructor make-c-type (base stars const-p)))
  "A C type as the header spells it: base words, number of stars, and whether
what the first star points to is const."
  (base "" :type string)
  (stars 0 :type (integer 0))
  (const-p nil))

(defstruct parameter
  "A parameter of a prototype: its C name (or NIL) and its type."
  (name nil)
  type)

(defstruct prototype
  "A fixed-arity SDL_DECLSPEC prototype."
  name
  result
  (parameters '() :type list))

(defstruct member-slot
  "A member of a struct or union. COUNT is the length of an array, or NIL."
  name
  type
  (count nil))

(defstruct aggregate
  "A struct or union with members. KIND is :STRUCT or :UNION."
  name
  kind
  (members '() :type list))

(defstruct define
  "A #define line. BODY is a list of tokens."
  name
  (function-p nil)
  (parameters '() :type list)
  (body '() :type list))

(defstruct bindings
  "What the generator takes from the bound headers. The lists are built in
reverse and turned round by READ-BINDINGS."
  (constants '() :type list)
  (values-by-name (make-hash-table :test #'equal))
  (prototypes '() :type list)
  (aggregates '() :type list)
  (skipped-count 0 :type (integer 0)))

;;; --- text to tokens ---

(defun word-char-p (char)
  (or (alphanumericp char) (char= char #\_)))

(defun word-p (token)
  (and (stringp token) (plusp (length token)) (word-char-p (char token 0))))

(defun literal-end (text start)
  "The index after the string or character literal of TEXT that opens at START.
An unterminated literal ends at its line's end."
  (let ((quote (char text start)))
    (loop with index = (1+ start)
          while (< index (length text))
          do (let ((char (char text index)))
               (cond ((char= char #\\) (incf index 2))
                     ((char= char quote) (return (1+ index)))
                     ((char= char #\Newline) (return index))
                     (t (incf index))))
          finally (return (length text)))))

(defun strip-comments (text)
  "TEXT without C comments and carriage returns. Literals are copied as they
are, and a block comment leaves a space and its newlines."
  (with-output-to-string (out)
    (let ((index 0) (end (length text)))
      (flet ((next-is (char)
               (and (< (1+ index) end) (char= char (char text (1+ index))))))
        (loop while (< index end)
              do (let ((char (char text index)))
                   (cond ((char= char #\Return) (incf index))
                         ((and (char= char #\/) (next-is #\*))
                          (let ((close (or (search "*/" text :start2 (+ index 2)) end)))
                            (write-char #\Space out)
                            (loop for position from index below close
                                  when (char= #\Newline (char text position))
                                    do (write-char #\Newline out))
                            (setf index (min end (+ close 2)))))
                         ((and (char= char #\/) (next-is #\/))
                          (setf index (or (position #\Newline text :start index) end)))
                         ((or (char= char #\") (char= char #\'))
                          (let ((close (min end (literal-end text index))))
                            (write-string text out :start index :end close)
                            (setf index close)))
                         (t (write-char char out) (incf index)))))))))

(defun join-continued-lines (text)
  "TEXT with each backslash at a line's end, and that line end, as a space."
  (with-output-to-string (out)
    (loop with start = 0
          for backslash = (search '(#\\ #\Newline) text :start2 start)
          do (write-string text out :start start :end backslash)
          while backslash
          do (write-char #\Space out)
             (setf start (+ backslash 2)))))

(defun tokenize (text)
  "The C tokens of TEXT as strings: words and numbers, literals, the ellipsis,
and every other character alone."
  (let ((tokens '()) (index 0) (end (length text)))
    (loop while (< index end)
          do (let ((char (char text index)))
               (cond ((member char '(#\Space #\Tab #\Newline #\Page #\Return)) (incf index))
                     ((word-char-p char)
                      (let ((stop (or (position-if-not #'word-char-p text :start index) end)))
                        (push (subseq text index stop) tokens)
                        (setf index stop)))
                     ((or (char= char #\") (char= char #\'))
                      (let ((stop (min end (literal-end text index))))
                        (push (subseq text index stop) tokens)
                        (setf index stop)))
                     ((and (<= (+ index 3) end) (string= "..." text :start2 index :end2 (+ index 3)))
                      (push "..." tokens)
                      (incf index 3))
                     (t (push (string char) tokens) (incf index)))))
    (nreverse tokens)))

(defun token= (token string)
  (and (stringp token) (string= token string)))

(defun has-token-p (string tokens)
  (member string tokens :test #'equal))

(defun split-tokens (tokens separator)
  "TOKENS cut at each SEPARATOR that is not inside parentheses. No tokens, no parts."
  (let ((parts '()) (part '()) (depth 0))
    (dolist (token tokens)
      (cond ((and (zerop depth) (token= token separator))
             (push (nreverse part) parts)
             (setf part '()))
            (t (cond ((token= token "(") (incf depth))
                     ((token= token ")") (decf depth)))
               (push token part))))
    (when (or part parts)
      (push (nreverse part) parts))
    (nreverse parts)))

(defun outer-tokens (tokens)
  "The TOKENS that are not inside parentheses."
  (let ((depth 0))
    (loop for token in tokens
          when (token= token ")") do (decf depth)
          when (and (zerop depth) (not (token= token ")")) (not (token= token "(")))
            collect token
          when (token= token "(") do (incf depth))))

(defun split-group (tokens open close)
  "TOKENS start with OPEN. Two values: the tokens up to the CLOSE that matches,
and the tokens after it. The second value is :OPEN when nothing matches."
  (let ((depth 0) (inside '()))
    (loop for rest on tokens
          for token = (first rest)
          do (cond ((token= token open)
                    (when (plusp depth) (push token inside))
                    (incf depth))
                   ((token= token close)
                    (decf depth)
                    (when (zerop depth)
                      (return (values (nreverse inside) (rest rest))))
                    (push token inside))
                   (t (push token inside)))
          finally (return (values (nreverse inside) :open)))))

;;; --- tokens to items ---

(defun read-define (line)
  "The DEFINE of LINE, the text after its #, or NIL for another directive."
  (let* ((text (string-left-trim '(#\Space #\Tab) line))
         (end (length text)))
    (when (and (< 7 end) (string= "define" text :end2 6) (not (word-char-p (char text 6))))
      (let* ((name-start (position-if #'word-char-p text :start 6))
             (name-end (and name-start
                            (or (position-if-not #'word-char-p text :start name-start) end))))
        (when name-start
          (let* ((name (subseq text name-start name-end))
                 (function-p (and (< name-end end) (char= #\( (char text name-end))))
                 (close (if function-p
                            (or (position #\) text :start name-end)
                                (error "#define ~A has no closing parenthesis." name))
                            nil)))
            (make-define :name name
                         :function-p function-p
                         :parameters (and function-p
                                          (remove "," (tokenize (subseq text (1+ name-end) close))
                                                  :test #'equal))
                         :body (tokenize (subseq text (if close (1+ close) name-end))))))))))

(defun header-tokens (text)
  "The tokens of the header TEXT, with a DEFINE in the place of each #define line."
  (loop for line in (uiop:split-string (join-continued-lines (strip-comments text))
                                       :separator '(#\Newline))
        for start = (position-if-not (lambda (char) (member char '(#\Space #\Tab))) line)
        if (and start (char= #\# (char line start)))
          append (let ((define (read-define (subseq line (1+ start)))))
                   (and define (list define)))
        else
          append (tokenize line)))

(defun expand-macro (define arguments)
  "The body of the function-like DEFINE for ARGUMENTS (lists of tokens), with
the words around ## pasted."
  (let ((tokens (loop for token in (define-body define)
                      for position = (position token (define-parameters define) :test #'equal)
                      append (if position
                                 (copy-list (nth position arguments))
                                 (list token))))
        (expanded '()))
    (loop while tokens
          do (if (and expanded (rest (rest tokens))
                      (token= (first tokens) "#") (token= (second tokens) "#"))
                 (setf (first expanded) (concatenate 'string (first expanded) (third tokens))
                       tokens (nthcdr 3 tokens))
                 (push (pop tokens) expanded)))
    (nreverse expanded)))

(defun cut-items (tokens &key strict)
  "The items of TOKENS in order: each DEFINE, and the tokens of each declaration
without its semicolon. The braces of extern \"C\" are dropped, and so is an
inline function with its body. A function-like macro that writes a typedef is
expanded where a declaration starts: that is how SDL_vulkan.h names its handles.
With STRICT a brace that does not close is an error. So is, always, a brace group
that would be dropped although it is an extern \"C\" block or exports a function."
  (let ((items '()) (pending '()) (type-macros '()))
    (loop while tokens
          do (let* ((token (pop tokens))
                    (macro (and (null pending)
                                (stringp token)
                                (token= (first tokens) "(")
                                (find token type-macros :key #'define-name :test #'string=))))
               (cond ((define-p token)
                      (push token items)
                      (when (and (define-function-p token)
                                 (token= (first (define-body token)) "typedef")
                                 (not (find (define-name token) type-macros
                                            :key #'define-name :test #'string=)))
                        (push token type-macros)))
                     (macro
                      (multiple-value-bind (arguments after) (split-group tokens "(" ")")
                        (setf tokens (if (eq after :open)
                                         '()
                                         (append (expand-macro macro (split-tokens arguments ","))
                                                 after)))))
                     ((token= token "{")
                      (if (equal pending '("\"C\"" "extern"))
                          (setf pending '())
                          (multiple-value-bind (inside after) (split-group (cons token tokens) "{" "}")
                            (when (or (equal (first pending) "\"C\"")
                                      (has-token-p "SDL_DECLSPEC" inside))
                              (error "Cannot read what stands before the brace of a block of declarations:~%  ~{~A~^ ~} {"
                                     (reverse pending)))
                            (when (eq after :open)
                              (when strict
                                (error "No closing brace after~%  ~{~A~^ ~}" (reverse pending)))
                              (setf after '()))
                            (setf tokens after)
                            (cond ((member (first (last pending)) '("typedef" "struct" "union" "enum")
                                           :test #'equal)
                                   (push "{" pending)
                                   (dolist (each inside)
                                     (if (define-p each)
                                         (push each items)
                                         (push each pending)))
                                   (push "}" pending))
                                  (t (setf pending '()))))))
                     ((token= token "}"))
                     ((token= token ";")
                      (when pending
                        (push (nreverse pending) items)
                        (setf pending '())))
                     (t (push token pending)))))
    (nreverse items)))

(defun read-items (file &key strict)
  (cut-items (header-tokens (uiop:read-file-string file :external-format :latin-1))
             :strict strict))

;;; --- integers ---

(defun integer-literal (token)
  "The value of the C integer literal TOKEN (decimal, 0x hex, leading-0 octal,
u and l suffixes), or NIL when TOKEN is not one."
  (let* ((digits (string-right-trim "uUlL" token))
         (hex-p (and (> (length digits) 2) (string-equal "0x" digits :end2 2)))
         (radix (cond (hex-p 16)
                      ((and (> (length digits) 1) (char= #\0 (char digits 0))) 8)
                      (t 10)))
         (start (if hex-p 2 0)))
    (and (< start (length digits))
         (loop for index from start below (length digits)
               always (digit-char-p (char digits index) radix))
         (parse-integer digits :start start :radix radix))))

(defun integer-value (name tokens constants)
  "The value of the integer constant expression TOKENS, or NIL when it holds
anything but integer literals, names in the table CONSTANTS, parentheses,
SDL_UINT64_C( ), unary -, << and |. An error that gives NAME when a value on the
way fits no 64-bit type, or is an int in C (made of literals with no suffix that
are ints) and does not fit one."
  (let ((expression tokens))
    ;; Each reader returns the value and whether C computes it as an int. A name
    ;; counts as no int: its type is not recorded.
    (labels ((fail () (return-from integer-value nil))
             (next-p (token) (token= (first tokens) token))
             (expect (token) (if (next-p token) (pop tokens) (fail)))
             (in-range (value int-p)
               (unless (typep value (if int-p
                                        '(signed-byte 32)
                                        '(or (signed-byte 64) (unsigned-byte 64))))
                 (error "~A is outside the range of its C type: ~{~A~^ ~}" name expression))
               (values value int-p))
             (alternatives ()
               (multiple-value-bind (value int-p) (shifted)
                 (loop while (next-p "|")
                       do (pop tokens)
                          (multiple-value-bind (more more-int-p) (shifted)
                            (setf value (logior value more)
                                  int-p (and int-p more-int-p))))
                 (values value int-p)))
             (shifted ()
               (multiple-value-bind (value int-p) (unary)
                 (loop while (next-p "<")
                       do (pop tokens)
                          (expect "<")
                          (let ((count (unary)))
                            (unless (<= 0 count 63) (fail))
                            (setf value (in-range (ash value count) int-p))))
                 (values value int-p)))
             (unary ()
               (cond ((next-p "-")
                      (pop tokens)
                      (multiple-value-bind (value int-p) (unary)
                        (in-range (- value) int-p)))
                     ((next-p "SDL_UINT64_C") (pop tokens) (values (grouped) nil))
                     ((next-p "(") (grouped))
                     ((word-p (first tokens))
                      (let* ((token (pop tokens))
                             (literal (integer-literal token)))
                        (if literal
                            (in-range literal (and (typep literal '(signed-byte 32))
                                                   (not (find (char token (1- (length token))) "uUlL"))))
                            (values (or (gethash token constants) (fail)) nil))))
                     (t (fail))))
             (grouped ()
               (expect "(")
               (multiple-value-prog1 (alternatives) (expect ")"))))
      (let ((value (alternatives)))
        (if tokens nil value)))))

;;; --- types ---

(defparameter *type-words*
  '("void" "char" "short" "int" "long" "float" "double" "signed" "unsigned" "bool")
  "C type keywords: the last word of a parameter is its name unless it is one of these.")

(defparameter *tag-words* '("struct" "union" "enum")
  "Words before a tag. SDL gives a tag and its typedef one name, so they are dropped.")

(defun read-type (tokens declaration &key named-p)
  "The C-TYPE of TOKENS and, with NAMED-P, the name declared with it or NIL."
  (let* ((star (position "*" tokens :test #'equal))
         (before (subseq tokens 0 star))
         (after (and star (nthcdr star tokens)))
         (stars (count "*" after :test #'equal))
         (words (remove-if (lambda (token) (or (token= token "const")
                                               (member token *tag-words* :test #'equal)))
                           before))
         (names (remove-if (lambda (token) (or (token= token "const") (token= token "*"))) after))
         (name nil))
    (cond (star
           (setf name (first names)))
          ((and named-p (rest words)
                (not (member (first (last words)) *type-words* :test #'equal)))
           (setf name (first (last words))
                 words (butlast words))))
    (when (or (null words)
              (rest names)
              (and name (not named-p))
              (notevery #'word-p words)
              (notevery #'word-p names))
      (error "Cannot read the type ~{~A~^ ~} of~%  ~{~A~^ ~}" tokens declaration))
    (values (make-c-type (format nil "~{~A~^ ~}" words) stars (has-token-p "const" before))
            name)))

(defun function-pointer-name (tokens)
  "The name NAME of TOKENS when they read as RESULT ( ... * NAME ) ( ... )."
  (let ((open (position "(" tokens :test #'equal)))
    (when open
      (multiple-value-bind (inside after) (split-group (nthcdr open tokens) "(" ")")
        (and (has-token-p "*" inside)
             (word-p (first (last inside)))
             (listp after)
             (token= (first after) "(")
             (first (last inside)))))))

(defun read-braces (tokens)
  "For a declaration with a brace group: its kind word, its tag or NIL, the
tokens inside the braces and the name after them or NIL."
  (let* ((open (position "{" tokens :test #'equal))
         (close (position "}" tokens :test #'equal :from-end t))
         (head (remove "typedef" (subseq tokens 0 open) :test #'equal))
         (tail (nthcdr (1+ close) tokens)))
    (values (first head)
            (and (word-p (second head)) (second head))
            (subseq tokens (1+ open) close)
            (and (token= (first tokens) "typedef")
                 (word-p (first (last tail)))
                 (first (last tail))))))

(defun note-type (name kind types)
  "Record in TYPES that the type NAME is KIND: :ENUM, :POINTER, :OPAQUE,
:AGGREGATE, or the C-TYPE it is another name of. Both branches of an #if are
read, and the first definition stays: SDL writes the 64-bit branch first. Only
an opaque struct that gets its members later is replaced."
  (let ((old (gethash name types)))
    (when (or (null old) (and (eq old :opaque) (eq kind :aggregate)))
      (setf (gethash name types) kind))))

(defun note-typedef (tokens types)
  "Record what TOKENS, a typedef without braces and without that word, names."
  (let ((name (first (last tokens)))
        (function-pointer (function-pointer-name tokens)))
    (cond (function-pointer
           (note-type function-pointer :pointer types))
          ((or (not (word-p name)) (has-token-p "(" tokens) (has-token-p "[" tokens)))
          ((has-token-p "*" tokens)
           (note-type name :pointer types))
          (t
           (let ((words (remove-if (lambda (token)
                                     (or (token= token "const")
                                         (member token *tag-words* :test #'equal)))
                                   (butlast tokens))))
             (cond ((or (null words) (notevery #'word-p words)))
                   ((has-token-p "enum" tokens)
                    (note-type name :enum types))
                   ((equal words (list name))
                    (note-type name :opaque types))
                   (t
                    (when (intersection '("struct" "union") tokens :test #'equal)
                      (note-type (first words) :opaque types))
                    (note-type name (make-c-type (format nil "~{~A~^ ~}" words) 0 nil) types))))))))

(defun note-types (items types)
  "Record in the table TYPES the types ITEMS define. What is not read as a type
definition is passed over: a type that is missing is an error only where a bound
declaration uses it."
  (dolist (item items)
    (when (consp item)
      (cond ((and (has-token-p "{" item))
             (multiple-value-bind (kind tag inside name) (read-braces item)
               (declare (ignore inside))
               (when (member kind *tag-words* :test #'equal)
                 (dolist (each (remove-duplicates (remove nil (list tag name)) :test #'equal))
                   (note-type each (if (token= kind "enum") :enum :aggregate) types)))))
            ((token= (first item) "typedef")
             (note-typedef (rest item) types))
            ((and (member (first item) '("struct" "union") :test #'equal)
                  (word-p (second item))
                  (null (rest (rest item))))
             (note-type (second item) :opaque types))))))

;;; --- bound headers ---

(defun add-constant (name value bindings)
  "Record a constant. The same name with the same value again is one constant."
  (let ((old (gethash name (bindings-values-by-name bindings))))
    (cond ((null old)
           (setf (gethash name (bindings-values-by-name bindings)) value)
           (push (cons name value) (bindings-constants bindings)))
          ((/= old value)
           (error "The headers define ~A as ~D and as ~D." name old value)))))

(defun annotation-p (token types)
  "True for an all-capital SDL_ word that is not a type: a macro that tells a
compiler or an analyser something, and no part of the prototype."
  (and (stringp token)
       (< 4 (length token))
       (string= "SDL_" token :end2 4)
       (notany #'lower-case-p token)
       (every #'word-char-p token)
       (not (gethash token types))))

(defun remove-annotations (tokens types)
  "TOKENS without SDLCALL and without annotations and their arguments. The word
after SDLCALL is the function's name, however it is spelled."
  (loop while tokens
        for token = (pop tokens)
        if (token= token "SDLCALL")
          when tokens collect (pop tokens) end
        else if (annotation-p token types)
               do (when (token= (first tokens) "(")
                    (multiple-value-bind (inside after) (split-group tokens "(" ")")
                      (declare (ignore inside))
                      (setf tokens (if (eq after :open) '() after))))
        else collect token))

(defun read-parameter (tokens declaration)
  (let ((function-pointer (function-pointer-name tokens))
        (bracket (position "[" tokens :test #'equal)))
    (if function-pointer
        (make-parameter :name function-pointer :type (make-c-type "void" 1 nil))
        (multiple-value-bind (type name)
            (read-type (subseq tokens 0 bracket) declaration :named-p t)
          ;; an array parameter is a pointer
          (when bracket (incf (c-type-stars type)))
          (make-parameter :name name :type type)))))

(defun read-prototype (tokens types)
  "TOKENS start after extern SDL_DECLSPEC. The PROTOTYPE, or for a prototype
that is skipped its name: one with ... or a va_list among its own parameters. One
with them only in the parameters of a callback is an error: it is no variadic
function, and no Lisp callback can be passed to it."
  (let* ((clean (remove-annotations tokens types))
         (open (position "(" clean :test #'equal))
         (name (and open (plusp open) (nth (1- open) clean))))
    (unless (word-p name)
      (error "Cannot read the prototype~%  ~{~A~^ ~}" tokens))
    (multiple-value-bind (inside after) (split-group (nthcdr open clean) "(" ")")
      (when after
        (error "Cannot read what follows the parameters of~%  ~{~A~^ ~}" tokens))
      (flet ((variadic-p (tokens)
               (or (has-token-p "..." tokens) (has-token-p "va_list" tokens))))
        (cond ((variadic-p (outer-tokens inside))
               name)
              ((variadic-p inside)
               (error "A callback parameter with ... or a va_list is not supported:~%  ~{~A~^ ~}"
                      tokens))
              (t
               (make-prototype
                :name name
                :result (read-type (subseq clean 0 (1- open)) tokens)
                :parameters (unless (equal inside '("void"))
                              (mapcar (lambda (part) (read-parameter part tokens))
                                      (split-tokens inside ","))))))))))

(defun read-enum (inside bindings)
  "Record the members of an enum, the tokens INSIDE its braces. They are ints in
C, and so is every value of the enum that crosses the FFI."
  (let ((next 0))
    (dolist (part (remove nil (split-tokens inside ",")))
      (destructuring-bind (name &optional equals &rest expression) part
        (let ((value (cond ((null equals) next)
                           ((token= equals "=")
                            (integer-value name expression
                                           (bindings-values-by-name bindings))))))
          (unless (and value (word-p name))
            (error "Cannot read the enum member ~{~A~^ ~}." part))
          (unless (typep value '(signed-byte 32))
            (error "The enum member ~A is ~D, which is no int." name value))
          (add-constant name value bindings)
          (setf next (1+ value)))))))

(defun read-members (tokens bindings)
  "The MEMBER-SLOTs of TOKENS, one line of a struct: one type, one or more names."
  (when (or (has-token-p "{" tokens) (has-token-p ":" tokens))
    (error "A nested struct or a bit field is not supported:~%  ~{~A~^ ~}" tokens))
  (let ((base nil))
    (loop for part in (split-tokens tokens ",")
          for bracket = (position "[" part :test #'equal)
          for function-pointer = (function-pointer-name part)
          collect
          (if function-pointer
              (make-member-slot :name function-pointer :type (make-c-type "void" 1 nil))
              (let ((count (when bracket
                             (multiple-value-bind (inside after)
                                 (split-group (nthcdr bracket part) "[" "]")
                               (or (and (null after)
                                        (integer-value "An array length" inside
                                                       (bindings-values-by-name bindings)))
                                   (error "Cannot read the array~%  ~{~A~^ ~}" tokens))))))
                (multiple-value-bind (type name)
                    ;; after a comma the base type of the first name holds
                    (read-type (append base (subseq part 0 bracket)) tokens :named-p t)
                  (unless name
                    (error "A member with no name:~%  ~{~A~^ ~}" tokens))
                  (unless base
                    (setf base (append (and (c-type-const-p type) (list "const"))
                                       (uiop:split-string (c-type-base type)))))
                  (make-member-slot :name name :type type :count count)))))))

(defun read-aggregate (kind name inside bindings)
  (push (make-aggregate :name name
                        :kind (if (token= kind "union") :union :struct)
                        :members (loop for part in (remove nil (split-tokens inside ";"))
                                       append (read-members part bindings)))
        (bindings-aggregates bindings)))

(defun read-define-constant (define bindings)
  "Record the constant of an object-like macro with an integer body."
  (unless (define-function-p define)
    (let ((value (integer-value (define-name define) (define-body define)
                                (bindings-values-by-name bindings))))
      (when value
        (add-constant (define-name define) value bindings)))))

(defun exported-prototype-tokens (item)
  "What follows extern SDL_DECLSPEC in ITEM, or NIL."
  (let ((start (search '("extern" "SDL_DECLSPEC") item :test #'equal)))
    (and start (nthcdr (+ start 2) item))))

(defun read-bound-header (file items types bindings &key (only nil only-p))
  "Add to BINDINGS what ITEMS, the items of the bound header FILE, declare.
With ONLY, a list of C names, add those functions and nothing else."
  (let ((seen '()))
    (dolist (item items)
      (cond ((define-p item)
             (unless only-p
               (read-define-constant item bindings)))
            ((exported-prototype-tokens item)
             (let* ((tokens (exported-prototype-tokens item))
                    (wanted-p (or (not only-p) (intersection only tokens :test #'equal)))
                    (prototype (and wanted-p (read-prototype tokens types)))
                    (name (if (prototype-p prototype) (prototype-name prototype) prototype)))
               (when (and prototype (or (not only-p) (has-token-p name only)))
                 (push name seen)
                 (if (prototype-p prototype)
                     (push prototype (bindings-prototypes bindings))
                     (incf (bindings-skipped-count bindings))))))
            ((and (not only-p) (has-token-p "{" item))
             (multiple-value-bind (kind tag inside name) (read-braces item)
               (cond ((token= kind "enum")
                      (read-enum inside bindings))
                     ((member kind *tag-words* :test #'equal)
                      (read-aggregate kind
                                      (or name tag (error "A ~A with no name in ~A." kind file))
                                      inside bindings))
                     (t (error "Cannot read in ~A:~%  ~{~A~^ ~}" file item)))))))
    (let ((missing (set-difference only seen :test #'equal)))
      (when missing
        (error "~A does not declare ~{~A~^, ~}." file (sort missing #'string<))))))

(defun read-bindings (include-directory headers)
  "Two values: the BINDINGS of HEADERS, each list in header order, and the table
of every type the headers of SDL3/ in INCLUDE-DIRECTORY name."
  (let* ((directory (merge-pathnames "SDL3/" (uiop:ensure-directory-pathname include-directory)))
         (files (sort (uiop:directory-files directory "*.h") #'string< :key #'file-namestring))
         (whole-headers (remove-if #'consp headers))
         (types (make-hash-table :test #'equal))
         (bindings (make-bindings))
         (items-by-name (loop for file in files
                              for name = (file-namestring file)
                              collect (cons name (read-items file :strict (has-token-p name whole-headers))))))
    (loop for (nil . items) in items-by-name
          do (note-types items types))
    (dolist (header headers)
      (destructuring-bind (name &rest only) (uiop:ensure-list header)
        (let ((entry (or (assoc name items-by-name :test #'string=)
                         (error "There is no header ~A in ~A." name directory))))
          (if (consp header)
              (read-bound-header name (cdr entry) types bindings :only only)
              (read-bound-header name (cdr entry) types bindings)))))
    (setf (bindings-constants bindings) (nreverse (bindings-constants bindings))
          (bindings-prototypes bindings) (nreverse (bindings-prototypes bindings))
          (bindings-aggregates bindings) (nreverse (bindings-aggregates bindings)))
    (values bindings types)))
