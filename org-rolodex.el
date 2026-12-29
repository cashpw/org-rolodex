;;; org-rolodex.el --- Org-mode contact format, query, and validation -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cash Prokop-Weaver

;; Author: Cash Prokop-Weaver <cashbweaver@gmail.com>
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: outlines, comm, convenience
;; URL: https://github.com/cashpw/org-rolodex
;; SPDX-License-Identifier: GPL-3.0-or-later

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; `org-rolodex' defines a plain-text Org contact format, a pure parser,
;; completion-driven lookup and copy commands, and a pure validator with
;; `compilation-mode' and batch CI reporting.
;;
;; Contacts can live as level-0 file notes (with a top-of-file
;; `:PROPERTIES:' drawer, `#+title:', and `#+filetags:') or as level-1+
;; Org headings, marked by a local tag (default `:contact:').  Fields
;; use unprefixed native Org properties with optional underscore labels
;; (`:EMAIL:', `:EMAIL_WORK:', `:PHONE_CELL_2:', `:ADDRESS_HOME:',
;; `:URL_WEB:', `:BIRTHDAY:').
;;
;; Core `org-rolodex' has zero third-party dependencies and does not
;; load `org' or `message' at require time.  Optional companion libraries
;; provide an `org-mem' index adapter (`org-rolodex-org-mem') and
;; `message-mode' email composition helpers (`org-rolodex-message').

;;; Code:

(require 'cl-lib)
(require 'compile)
(require 'subr-x)

(declare-function org-agenda-files "org" (&optional unrestricted archives))
(declare-function org-fold-show-context "org-fold" (&optional key))
(declare-function org-fold-show-entry "org-fold" (&optional hide-drawers))

;;; Errors, customization, and constants

(define-error 'org-rolodex-error "Org-rolodex error")
(define-error 'org-rolodex-source-error
  "Org-rolodex source error"
  'org-rolodex-error)

(defgroup org-rolodex nil
  "Org-mode contact format, query, and validation."
  :group 'org
  :prefix "org-rolodex-")

(defcustom org-rolodex-files nil
  "Org files or directories scanned by `org-rolodex-source-files'.
May be nil, a list of file or directory paths, or a zero-argument
function returning a list of paths.  When nil, falls back to
`org-directory' if bound and an existing directory, then
`org-agenda-files' when already bound and non-nil, then `~/org' if
that directory exists."
  :type '(choice (const :tag "Auto-detect" nil)
                 (repeat :tag "Files or directories" file)
                 (function :tag "Function returning paths"))
  :group 'org-rolodex)

(defcustom org-rolodex-source-function #'org-rolodex-source-files
  "Zero-argument function returning a list of `org-rolodex-contact' structs."
  :type '(choice (function-item :tag "Scan Org files directly"
                                org-rolodex-source-files)
                 (function-item :tag "Use org-mem index"
                                org-rolodex-source-org-mem)
                 (function :tag "Custom source function"))
  :group 'org-rolodex)

(defcustom org-rolodex-tag "contact"
  "Local Org tag marking an entry as a contact.
Tag matching is strictly local and never uses Org tag inheritance.
When nil, tag filtering is disabled and every scanned entry is treated
as a contact."
  :type '(choice (string :tag "Local Org tag")
                 (const :tag "Match all scanned entries" nil))
  :group 'org-rolodex)

(defcustom org-rolodex-aliases-property "ROAM_ALIASES"
  "Org property name holding quoted-token aliases for a contact.
Values are parsed with `split-string-and-unquote'.  When nil, alias
parsing is disabled."
  :type '(choice (string :tag "Property name")
                 (const :tag "Disable aliases" nil))
  :group 'org-rolodex)

(defcustom org-rolodex-file-exclude-regexp
  "\\.sync-conflict-\\|/\\.#\\|_archive\\(\\.org\\)?\\'"
  "Regular expression matching file paths to exclude from scanning.
When nil, no paths are excluded by pattern."
  :type '(choice (regexp :tag "Path exclusion regexp")
                 (const :tag "Exclude nothing" nil))
  :group 'org-rolodex)

(defcustom org-rolodex-ignored-diagnostics nil
  "List of diagnostic code symbols suppressed during validation.
Entries match the `code' slot of `org-rolodex-diagnostic', for example
`name-missing' or `birthday-active-timestamp'."
  :type '(repeat (symbol :tag "Diagnostic code"))
  :group 'org-rolodex)

(defconst org-rolodex-email-property "EMAIL"
  "Base Org property name for contact email addresses.")

(defconst org-rolodex-phone-property "PHONE"
  "Base Org property name for contact phone numbers.")

(defconst org-rolodex-address-property "ADDRESS"
  "Base Org property name for contact mailing addresses.")

(defconst org-rolodex-url-property "URL"
  "Base Org property name for contact URLs.")

(defconst org-rolodex-birthday-property "BIRTHDAY"
  "Base Org property name for contact birthdays.")

;; Matches Org 9.8.7 `org-heading-regexp' (strict ASCII space after stars).
(defconst org-rolodex--heading-regexp
  "^\\(\\*+\\)\\(?: +\\(.*?\\)\\)?[ \t]*$"
  "Regexp matching an Org heading line.")

;; Matches Org 9.8.7 `org-property-re'.
(defconst org-rolodex--property-regexp
  "^[ \t]*:\\([^ \t\n:]+\\):\\(?:[ \t]+\\(.*\\)\\|[ \t]*\\)$"
  "Regexp matching an Org property line inside a drawer.")

(defconst org-rolodex--verbatim-begin-regexp
  "^[ \t]*#\\+begin_\\(src\\|example\\|comment\\|export\\)\\(?:[ \t]\\|$\\)"
  "Regexp matching the start of a verbatim Org block.")

(defconst org-rolodex--invisible-char-regexp
  "[\x00-\x08\x0a-\x1f\x7f\u00a0\u00ad\u200b-\u200f\u2028-\u202e\u2060\u2066-\u2069\ufeff]"
  "Regexp matching invisible format and control characters in property values.")

(defconst org-rolodex-check--error-regexp
  "^\\(.+\\):\\([0-9]+\\): \\(?:\\(error\\)\\|\\(warning\\)\\) \\[[^]]+\\]: "
  "Compilation regexp matching `org-rolodex-check' diagnostic lines.")

(defvar org-rolodex--contact-history nil
  "Minibuffer history for `org-rolodex-read-contact'.")

(defvar org-rolodex--email-history nil
  "Minibuffer history for `org-rolodex-read-email'.")

(defvar org-rolodex--phone-history nil
  "Minibuffer history for `org-rolodex-read-phone'.")

(defvar org-rolodex--address-history nil
  "Minibuffer history for `org-rolodex-read-address'.")

;;; Immutable data structures and derived accessors

(cl-defstruct (org-rolodex-contact
               (:constructor org-rolodex-contact-create)
               (:copier nil))
  "Immutable representation of a single Org contact."
  (id nil :read-only t)
  (file nil :read-only t)
  (pos nil :read-only t)
  (level 0 :read-only t)
  (name nil :read-only t)
  (aliases nil :read-only t)
  (tags nil :read-only t)
  (emails nil :read-only t)
  (phones nil :read-only t)
  (addresses nil :read-only t)
  (urls nil :read-only t)
  (birthday nil :read-only t)
  (properties nil :read-only t))

(cl-defstruct (org-rolodex-diagnostic
               (:constructor org-rolodex-diagnostic-create)
               (:copier nil))
  "Immutable validation diagnostic for an `org-rolodex-contact'."
  (severity nil :read-only t)
  (code nil :read-only t)
  (field nil :read-only t)
  (message nil :read-only t)
  (file nil :read-only t)
  (line nil :read-only t)
  (pos nil :read-only t))

(defun org-rolodex-contact-display-name (contact)
  "Return the display name for CONTACT.
Uses the raw `name' slot when non-empty, else the base filename when
`file' is non-nil, else the empty string."
  (let ((name (org-rolodex-contact-name contact)))
    (if (and (stringp name) (not (string-empty-p name)))
        name
      (if-let* ((file (org-rolodex-contact-file contact)))
          (file-name-base file)
        ""))))

(defun org-rolodex-contact-names (contact)
  "Return deduplicated non-empty names for CONTACT.
Returns the display name followed by aliases in order, omitting blanks."
  (delete-dups
   (cl-loop for candidate in (cons (org-rolodex-contact-display-name contact)
                                   (org-rolodex-contact-aliases contact))
            when (and (stringp candidate) (not (string-empty-p candidate)))
            collect candidate)))

(defun org-rolodex-contact-property (contact key)
  "Return the first raw property value matching KEY on CONTACT, or nil.
Matching on KEY is ASCII case-insensitive."
  (when (stringp key)
    (cdr (cl-assoc key (org-rolodex-contact-properties contact)
                   :test #'string-equal-ignore-case))))

;;; Pure Org parsing helpers

(defun org-rolodex--ascii-trim (string)
  "Trim leading and trailing ASCII whitespace from STRING.
Preserves invisible Unicode characters such as U+200B and U+00A0 so
validation can report them explicitly."
  (string-trim string "[ \t\r\n]+" "[ \t\r\n]+"))

(defun org-rolodex--parse-key-label (key base)
  "Match Org property KEY case-insensitively against uppercase BASE prefix.
Returns `(t . LABEL)' when KEY matches `BASE', `BASE_<digits>', or
underscore-segmented `BASE_<SEGMENT>[_<SEGMENT>...][_<digits>]' (with
an optional single trailing `+' continuation marker), or nil otherwise.
LABEL is a capitalized string or nil when unlabeled."
  (let* ((case-fold-search nil)
         (clean (string-remove-suffix "+" (upcase key)))
         (prefix (concat base "_")))
    (cond
     ((string= clean base) (cons t nil))
     ((not (string-prefix-p prefix clean)) nil)
     (t
      (let ((suffix (substring clean (length prefix))))
        (cond
         ((string-match-p "\\`[0-9]+\\'" suffix) (cons t nil))
         ((string-match
           "\\`\\([A-Z][A-Z0-9]*\\(?:_[A-Z0-9]+\\)*?\\)\\(?:_[0-9]+\\)?\\'"
           suffix)
          (cons t (mapconcat #'capitalize
                             (split-string (match-string 1 suffix) "_")
                             " ")))))))))

(defun org-rolodex--parse-filetags (values)
  "Parse raw `#+filetags:' VALUES into a deduplicated list of local tags.
VALUES may be a single string or a list of strings, using either
colon-delimited (`:a:b:') or space-separated (`a b') Org syntax."
  (delete-dups
   (cl-loop for raw in (ensure-list values)
            when (stringp raw)
            nconc (split-string (substring-no-properties raw) "[ \t:]+" t))))

(defun org-rolodex--valid-gregorian-date-p (year month day)
  "Return non-nil if YEAR, MONTH, and DAY form a valid Gregorian date."
  (and (>= year 1)
       (<= 1 month 12)
       (<= 1 day (pcase month
                   ((or 4 6 9 11) 30)
                   (2 (if (or (zerop (% year 400))
                              (and (zerop (% year 4))
                                   (not (zerop (% year 100)))))
                          29 28))
                   (_ 31)))))

(defun org-rolodex-parse-birthday (raw)
  "Parse RAW birthday string into normalized ISO format, or nil if invalid.
Accepts `[YYYY-MM-DD [TOKEN] [HH:MM]]', active `<...>' timestamps, plain
`YYYY-MM-DD', and yearless `--MM-DD'.  Validates calendar dates with pure
Gregorian leap-year arithmetic and rejects year 0 and Org repeaters."
  (when (stringp raw)
    (let ((s (org-rolodex--ascii-trim (substring-no-properties raw)))
          (case-fold-search nil))
      (cond
       ((string-match "\\`--\\([0-9]\\{2\\}\\)-\\([0-9]\\{2\\}\\)\\'" s)
        (let ((month (string-to-number (match-string 1 s)))
              (day (string-to-number (match-string 2 s))))
          ;; Year 2000 is a leap year, permitting yearless --02-29.
          (when (org-rolodex--valid-gregorian-date-p 2000 month day)
            s)))
       ((string-match
         "\\`\\([0-9]\\{4\\}\\)-\\([0-9]\\{2\\}\\)-\\([0-9]\\{2\\}\\)\\'"
         s)
        (let ((year (string-to-number (match-string 1 s)))
              (month (string-to-number (match-string 2 s)))
              (day (string-to-number (match-string 3 s))))
          (when (org-rolodex--valid-gregorian-date-p year month day)
            s)))
       ((string-match
         (concat "\\`\\([[<]\\)"
                 "\\([0-9]\\{4\\}\\)-\\([0-9]\\{2\\}\\)-\\([0-9]\\{2\\}\\)"
                 "\\(?:[ \t]+\\([^] \t0-9.+>:-][^] \t>]*\\)\\)?"
                 "\\(?:[ \t]+\\([0-9]\\{1,2\\}\\):\\([0-9]\\{2\\}\\)\\)?"
                 "\\([]>]\\)\\'")
         s)
        (let ((open (match-string 1 s))
              (year (string-to-number (match-string 2 s)))
              (month (string-to-number (match-string 3 s)))
              (day (string-to-number (match-string 4 s)))
              (hour-str (match-string 6 s))
              (min-str (match-string 7 s))
              (close (match-string 8 s)))
          (when (and (string= close (if (string= open "[") "]" ">"))
                     (org-rolodex--valid-gregorian-date-p year month day)
                     (or (null hour-str)
                         (and (<= 0 (string-to-number hour-str) 23)
                              (<= 0 (string-to-number min-str) 59))))
            (format "%04d-%02d-%02d" year month day))))
       (t nil)))))

(defun org-rolodex--key-eq-p (key base)
  "Return non-nil if Org property KEY equals BASE (with optional trailing `+')."
  (and (stringp base)
       (not (string-empty-p base))
       (string-equal-ignore-case (string-remove-suffix "+" key) base)))

(cl-defun org-rolodex-parse-entry (&key file pos (level 0) name tags properties)
  "Build an immutable `org-rolodex-contact' from parsed Org entry fields.
FILE is the canonical file path or nil.  POS is the character offset or
nil.  LEVEL is the Org heading level (0 for a file-level entry).  NAME
is the raw title or heading text (coerced to nil when blank).  TAGS is a
list of local tag strings.  PROPERTIES is an alist of `(KEY . VALUE)'
pairs in drawer order."
  (let ((norm-props nil)
        (norm-tags
         (delete-dups
          (cl-loop for tag in tags
                   for clean = (and (stringp tag)
                                    (org-rolodex--ascii-trim
                                     (substring-no-properties tag)))
                   when (and clean (not (string-empty-p clean)))
                   collect clean)))
        (norm-name (when (stringp name)
                     (let ((trimmed (org-rolodex--ascii-trim
                                     (substring-no-properties name))))
                       (unless (string-empty-p trimmed) trimmed))))
        (id nil)
        (aliases nil)
        (emails nil)
        (phones nil)
        (addresses nil)
        (urls nil)
        (birthday nil))
    (dolist (pair properties)
      (let* ((raw-k (car pair))
             (raw-v (cdr pair))
             (k (upcase (substring-no-properties
                         (if (stringp raw-k) raw-k (format "%s" raw-k)))))
             (v (if raw-v
                    (substring-no-properties
                     (if (stringp raw-v) raw-v (format "%s" raw-v)))
                  ""))
             (tv (org-rolodex--ascii-trim v)))
        (push (cons k v) norm-props)
        (unless (string-empty-p tv)
          (cond
           ((org-rolodex--key-eq-p k "ID")
            (unless id (setq id tv)))
           ((org-rolodex--key-eq-p k org-rolodex-aliases-property)
            (dolist (alias (ignore-errors (split-string-and-unquote tv)))
              (let ((trimmed (org-rolodex--ascii-trim alias)))
                (unless (string-empty-p trimmed)
                  (push trimmed aliases)))))
           ((org-rolodex--key-eq-p k org-rolodex-birthday-property)
            (unless birthday (setq birthday (org-rolodex-parse-birthday tv))))
           ((when-let* ((m (org-rolodex--parse-key-label
                            k org-rolodex-email-property)))
              (push (cons (cdr m) tv) emails)))
           ((when-let* ((m (org-rolodex--parse-key-label
                            k org-rolodex-phone-property)))
              (push (cons (cdr m) tv) phones)))
           ((when-let* ((m (org-rolodex--parse-key-label
                            k org-rolodex-address-property)))
              (push (cons (cdr m) tv) addresses)))
           ((when-let* ((m (org-rolodex--parse-key-label
                            k org-rolodex-url-property)))
              (push (cons (cdr m) tv) urls)))))))
    (org-rolodex-contact-create
     :id id
     :file file
     :pos pos
     :level (or level 0)
     :name norm-name
     :aliases (delete-dups (nreverse aliases))
     :tags norm-tags
     :emails (nreverse emails)
     :phones (nreverse phones)
     :addresses (nreverse addresses)
     :urls (nreverse urls)
     :birthday birthday
     :properties (nreverse norm-props))))

(defun org-rolodex--try-skip-verbatim-block ()
  "Skip a closed verbatim Org block at point and return non-nil.
Only skips when a matching `#+end_<TYPE>' exists before end of buffer so
unclosed draft blocks never swallow following contacts."
  (let ((case-fold-search t))
    (when (looking-at org-rolodex--verbatim-begin-regexp)
      (let* ((block-type (match-string-no-properties 1))
             (end-re (concat "^[ \t]*#\\+end_"
                             (regexp-quote block-type)
                             "[ \t]*$"))
             (end-pos (save-excursion
                        (forward-line 1)
                        (when (re-search-forward end-re nil t)
                          (forward-line 1)
                          (point)))))
        (when end-pos
          (goto-char end-pos)
          t)))))

(defun org-rolodex--entry-drawer-bounds-at (pos)
  "Return `(START . END)' of the `:PROPERTIES:' drawer for entry at POS, or nil.
START is the beginning of `:PROPERTIES:' and END is the beginning of `:END:'."
  (save-excursion
    (goto-char pos)
    (beginning-of-line)
    (if (looking-at-p "^\\*+ ")
        (progn
          (forward-line 1)
          ;; Allow at most one Org planning line before :PROPERTIES:.
          (let ((case-fold-search nil))
            (when (looking-at-p
                   "^[ \t]*\\(?:SCHEDULED\\|DEADLINE\\|CLOSED\\):")
              (forward-line 1))))
      ;; Level-0 :PROPERTIES: is valid only after blank lines or bare `#` comments.
      (while (and (not (eobp))
                  (looking-at-p "^[ \t]*\\(?:$\\|#\\(?:[ \t]\\|$\\)\\)"))
        (forward-line 1)))
    (let ((case-fold-search t))
      (when (looking-at-p "^[ \t]*:PROPERTIES:[ \t]*$")
        (let ((start (point)))
          (forward-line 1)
          (when (and (re-search-forward
                      "^\\(?:\\*+ \\|[ \t]*:END:[ \t]*$\\)" nil t)
                     (not (eq (char-after (match-beginning 0)) ?*)))
            (cons start (match-beginning 0))))))))

(defun org-rolodex--parse-drawer-region (start end)
  "Parse Org property pairs inside a closed drawer from START to END."
  (save-excursion
    (goto-char start)
    (forward-line 1)
    (let ((props nil))
      (while (< (point) end)
        (when (looking-at org-rolodex--property-regexp)
          (push (cons (match-string-no-properties 1)
                      (string-trim-right
                       (or (match-string-no-properties 2) "")
                       "[ \t\r]+"))
                props))
        (forward-line 1))
      (nreverse props))))

(defun org-rolodex--clean-heading-title (raw-title todo-keywords)
  "Strip Org metadata from RAW-TITLE using TODO-KEYWORDS.
Removes an exact leading TODO keyword, priority cookie, statistics
cookies, and Org bracket link markup while preserving plain text."
  (let ((s (org-rolodex--ascii-trim raw-title))
        (case-fold-search nil))
    (when (and todo-keywords
               (string-match
                (concat "\\`\\(?:" (regexp-opt todo-keywords) "\\)\\(?:[ \t]+\\|\\'\\)")
                s))
      (setq s (substring s (match-end 0))))
    (setq s (replace-regexp-in-string
             "\\`\\[#[^]\n]+\\]\\(?:[ \t]+\\|\\'\\)" "" s))
    (setq s (replace-regexp-in-string
             "\\[[0-9]*/[0-9]*\\]\\|\\[[0-9]*%\\]" "" s))
    (setq s (replace-regexp-in-string
             "\\[\\[[^]\n]+\\]\\[\\([^]\n]+\\)\\]\\]" "\\1" s))
    (setq s (replace-regexp-in-string
             "\\[\\[\\([^]\n]+\\)\\]\\]" "\\1" s))
    (setq s (org-rolodex--ascii-trim
             (replace-regexp-in-string "[ \t]\\{2,\\}" " " s)))
    (unless (string-empty-p s) s)))

(defun org-rolodex-parse-buffer (&optional file)
  "Parse Org contacts from the current buffer without activating `org-mode'.
FILE defaults to the canonical truename of the buffer\\='s visited file.
Returns a list of `org-rolodex-contact' structs in buffer order."
  (let ((resolved-file
         (or file
             (when-let* ((bfn (buffer-file-name (buffer-base-buffer))))
               (file-truename (expand-file-name bfn))))))
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (let ((level0-props nil)
              (level0-title nil)
              (filetag-lines nil)
              (file-todo-keywords nil)
              (contacts nil))
          (unless (looking-at-p "^\\*+ ")
            (when-let* ((bounds (org-rolodex--entry-drawer-bounds-at (point-min))))
              (setq level0-props (org-rolodex--parse-drawer-region
                                  (car bounds) (cdr bounds)))
              (goto-char (cdr bounds))
              (forward-line 1)))
          ;; Scan level-0 preamble keywords up to the first heading.
          (let ((case-fold-search t))
            (while (and (not (eobp)) (not (looking-at-p "^\\*+ ")))
              (unless (org-rolodex--try-skip-verbatim-block)
                (cond
                 ((looking-at "^[ \t]*#\\+title:[ \t]*\\(.*\\)$")
                  (unless level0-title
                    (let ((cand (org-rolodex--ascii-trim
                                 (match-string-no-properties 1))))
                      (unless (string-empty-p cand)
                        (setq level0-title cand)))))
                 ((looking-at "^[ \t]*#\\+filetags:[ \t]*\\(.*\\)$")
                  (push (match-string-no-properties 1) filetag-lines))
                 ((looking-at
                   "^[ \t]*#\\+\\(?:seq_\\|typ_\\)?todo:[ \t]*\\(.*\\)$")
                  (setq file-todo-keywords
                        (nconc file-todo-keywords
                               (cl-loop for tok in (split-string
                                                    (match-string-no-properties 1)
                                                    "[ \t]+" t)
                                        for clean = (and (not (string= tok "|"))
                                                         (replace-regexp-in-string
                                                          "([^)]*)\\'" "" tok))
                                        when (and clean (not (string-empty-p clean)))
                                        collect clean)))))
                (forward-line 1))))
          (let* ((filetags (org-rolodex--parse-filetags
                            (nreverse filetag-lines)))
                 (todo-keywords (or file-todo-keywords
                                    (bound-and-true-p org-todo-keywords-1)
                                    '("TODO" "DONE"))))
            (when (if org-rolodex-tag
                      (member org-rolodex-tag filetags)
                    (or level0-props level0-title filetags))
              (push (org-rolodex-parse-entry
                     :file resolved-file
                     :pos (point-min)
                     :level 0
                     :name level0-title
                     :tags filetags
                     :properties level0-props)
                    contacts))
            ;; Scan level-1+ headings.
            (while (not (eobp))
              (cond
               ((org-rolodex--try-skip-verbatim-block))
               ((looking-at org-rolodex--heading-regexp)
                (let* ((heading-pos (line-beginning-position))
                       (level (length (match-string-no-properties 1)))
                       (raw-rest (or (match-string-no-properties 2) ""))
                       (has-tags
                        (let ((case-fold-search nil))
                          (string-match
                           "\\`\\(?:\\(.*?\\)[ \t]+\\)?:\\([[:alnum:]_@#%:]+\\):\\'"
                           raw-rest)))
                       (raw-title (if has-tags
                                      (or (match-string 1 raw-rest) "")
                                    raw-rest))
                       (tags (when has-tags
                               (split-string (match-string 2 raw-rest) ":" t)))
                       (bounds (org-rolodex--entry-drawer-bounds-at heading-pos)))
                  (when bounds
                    (goto-char (cdr bounds)))
                  (forward-line 1)
                  (when (or (null org-rolodex-tag)
                            (member org-rolodex-tag tags))
                    (push (org-rolodex-parse-entry
                           :file resolved-file
                           :pos heading-pos
                           :level level
                           :name (org-rolodex--clean-heading-title
                                  raw-title todo-keywords)
                           :tags tags
                           :properties (when bounds
                                         (org-rolodex--parse-drawer-region
                                          (car bounds) (cdr bounds))))
                          contacts))))
               (t
                (forward-line 1)))))
          (nreverse contacts))))))

;;; Scoped open buffers and default file source

(defun org-rolodex--excluded-path-p (path)
  "Return non-nil if PATH matches `org-rolodex-file-exclude-regexp'."
  (and org-rolodex-file-exclude-regexp
       (string-match-p org-rolodex-file-exclude-regexp path)))

(defun org-rolodex-scan-open-buffers (&optional file-predicate)
  "Scan open file-visiting `org-mode' buffers matching FILE-PREDICATE.
Skips indirect buffers and paths matching `org-rolodex-file-exclude-regexp'.
When FILE-PREDICATE is non-nil, only buffers whose canonical
`file-truename' satisfies FILE-PREDICATE are included.

Returns `(CONTACTS . SEEN-HASH)' where SEEN-HASH records the canonical
truename of every in-scope open buffer (even clean or empty ones) so
callers do not re-read stale disk copies."
  (let ((seen (make-hash-table :test #'equal))
        (contacts nil))
    (dolist (buf (buffer-list))
      (unless (buffer-base-buffer buf)
        (with-current-buffer buf
          (when-let* (((derived-mode-p 'org-mode))
                      (bfn (buffer-file-name)))
            (let ((tn (file-truename (expand-file-name bfn))))
              (when (and (not (org-rolodex--excluded-path-p tn))
                         (or (null file-predicate)
                             (funcall file-predicate tn)))
                (puthash tn t seen)
                (setq contacts
                      (nconc contacts (org-rolodex-parse-buffer tn)))))))))
    (cons contacts seen)))

(defun org-rolodex--resolve-files (&optional files)
  "Resolve FILES or `org-rolodex-files' into a list of candidate paths."
  (let ((spec (or files org-rolodex-files)))
    (cond
     ((functionp spec) (funcall spec))
     ((stringp spec) (list spec))
     ((consp spec) spec)
     ((let ((org-dir (bound-and-true-p org-directory)))
        (when (and (stringp org-dir) (file-directory-p org-dir))
          (list org-dir))))
     ((and (fboundp 'org-agenda-files) (bound-and-true-p org-agenda-files))
      (org-agenda-files t nil))
     ((file-directory-p (expand-file-name "~/org"))
      (list (expand-file-name "~/org"))))))

(defun org-rolodex--collect-org-files (dir)
  "Recursively collect non-hidden, non-excluded `.org' files under DIR."
  (let ((result nil)
        (visited-dirs (make-hash-table :test #'equal)))
    (cl-labels
        ((walk (current)
           (let ((tn (condition-case nil
                         (file-truename current)
                       (file-error nil))))
             (when (and tn (not (gethash tn visited-dirs)))
               (puthash tn t visited-dirs)
               (dolist (entry (condition-case nil
                                  (directory-files current t nil t)
                                (file-error nil)))
                 (let ((base (file-name-nondirectory entry)))
                   (unless (or (string-prefix-p "." base)
                               (org-rolodex--excluded-path-p entry))
                     (cond
                      ((file-directory-p entry)
                       ;; Skip symlinked subdirectories so scanning stays inside DIR.
                       (unless (file-symlink-p entry)
                         (walk entry)))
                      ((and (file-regular-p entry)
                            (string-suffix-p ".org" base t))
                       (push entry result))))))))))
      (walk dir))
    (nreverse result)))

(defun org-rolodex-source-files (&optional files)
  "Return contacts by scanning open buffers and Org files on disk.
Optional FILES overrides `org-rolodex-files'.  Open buffers are scoped
to configured files and directories so unrelated buffers are ignored.
Disk files are deduplicated by `file-truename' and scanned in a single
hidden buffer without activating `org-mode'."
  (let ((file-truenames nil)
        (dir-truenames nil))
    (dolist (raw-path (org-rolodex--resolve-files files))
      (when (and (stringp raw-path) (file-exists-p raw-path))
        (let ((tn (file-truename (expand-file-name raw-path))))
          (unless (org-rolodex--excluded-path-p tn)
            (if (file-directory-p tn)
                (push (file-name-as-directory tn) dir-truenames)
              (push tn file-truenames))))))
    (setq file-truenames (delete-dups (nreverse file-truenames))
          dir-truenames (delete-dups (nreverse dir-truenames)))
    (let* ((scope-pred
            (lambda (tn)
              (or (member tn file-truenames)
                  (cl-some (lambda (dir)
                             (and (string-prefix-p dir tn)
                                  (string-suffix-p ".org" tn t)
                                  (not (string-match-p
                                        "\\(?:\\`\\|/\\)\\."
                                        (file-relative-name tn dir)))))
                           dir-truenames))))
           (open-result (org-rolodex-scan-open-buffers scope-pred))
           (open-contacts (car open-result))
           (seen (cdr open-result))
           (disk-files nil)
           (disk-contacts nil))
      (dolist (f file-truenames)
        (unless (gethash f seen)
          (puthash f t seen)
          (push f disk-files)))
      (dolist (dir dir-truenames)
        (dolist (f (org-rolodex--collect-org-files dir))
          (let ((tn (condition-case nil
                        (file-truename f)
                      (file-error nil))))
            (when (and tn
                       (not (org-rolodex--excluded-path-p tn))
                       (not (gethash tn seen)))
              (puthash tn t seen)
              (push tn disk-files)))))
      (setq disk-files (nreverse disk-files))
      (when disk-files
        (let ((scan-buf (generate-new-buffer " *org-rolodex-scan*")))
          (unwind-protect
              (with-current-buffer scan-buf
                (setq-local buffer-undo-list t)
                (let ((inhibit-modification-hooks t))
                  (dolist (tn disk-files)
                    (erase-buffer)
                    (when (condition-case nil
                              (progn (insert-file-contents tn) t)
                            (file-error nil))
                      (goto-char (point-min))
                      (when (or (null org-rolodex-tag)
                                (let ((case-fold-search nil))
                                  (search-forward org-rolodex-tag nil t)))
                        (setq disk-contacts
                              (nconc disk-contacts
                                     (org-rolodex-parse-buffer tn))))))))
            (when (buffer-live-p scan-buf)
              (kill-buffer scan-buf)))))
      (append open-contacts disk-contacts))))

;;; Query, completion, copy, and visit API

(defun org-rolodex-all (&optional predicate)
  "Return all contacts from `org-rolodex-source-function'.
When PREDICATE is non-nil, keep only contacts for which
`(funcall PREDICATE CONTACT)' returns non-nil."
  (let ((contacts (funcall org-rolodex-source-function)))
    (if predicate
        (cl-remove-if-not predicate contacts)
      contacts)))

(defun org-rolodex-by-id (id)
  "Return the first contact whose `:ID:' equals ID, or nil.
Scans `org-rolodex-all'; callers looking up many IDs should index the
result of `org-rolodex-all' directly."
  (when (and (stringp id) (not (string-empty-p id)))
    (cl-find id (org-rolodex-all)
             :key #'org-rolodex-contact-id
             :test #'equal)))

(defun org-rolodex--unique-candidate (base file table)
  "Return a collision-free candidate string for BASE not yet in TABLE.
Uses FILE base name first, then a numeric suffix when collisions remain."
  (if (not (gethash base table))
      base
    (let* ((file-label (if (and (stringp file) (not (string-empty-p file)))
                           (file-name-base file)
                         "buffer"))
           (with-file (format "%s (%s)" base file-label))
           (cand with-file)
           (n 2))
      (while (gethash cand table)
        (setq cand (format "%s #%d" with-file n)
              n (1+ n)))
      cand)))

(defun org-rolodex--affixate (candidates annotation-table)
  "Return batch-padded affixation triples for CANDIDATES using ANNOTATION-TABLE."
  (when candidates
    (let ((max-width (cl-loop for c in candidates maximize (string-width c))))
      (mapcar (lambda (cand)
                (let ((ann (gethash cand annotation-table)))
                  (list cand ""
                        (if (and (stringp ann) (not (string-empty-p ann)))
                            (propertize
                             (concat (make-string
                                      (+ 2 (- max-width (string-width cand)))
                                      ?\s)
                                     ann)
                             'face 'completions-annotations)
                          ""))))
              candidates))))

(defun org-rolodex--format-contact-label (contact)
  "Format display name and aliases for CONTACT as a completion prefix."
  (let ((display (org-rolodex-contact-display-name contact))
        (aliases (org-rolodex-contact-aliases contact)))
    (if aliases
        (format "%s [%s]" display (string-join aliases ", "))
      display)))

(defun org-rolodex--completing-read (prompt category history-var
                                            candidates cand-table ann-table)
  "Prompt with PROMPT over CANDIDATES and return the value from CAND-TABLE.
Attaches completion metadata CATEGORY and affixation from ANN-TABLE,
recording history in HISTORY-VAR."
  (let* ((table
          (lambda (str pred action)
            (if (eq action 'metadata)
                (list 'metadata
                      (cons 'category category)
                      (cons 'affixation-function
                            (lambda (cands)
                              (org-rolodex--affixate cands ann-table))))
              (complete-with-action action candidates str pred))))
         (completion-ignore-case t))
    (gethash (completing-read prompt table nil t nil history-var)
             cand-table)))

(defun org-rolodex-read-contact (&optional prompt predicate)
  "Prompt for a contact using completion and return the chosen struct.
PROMPT defaults to `\"Contact: \"'.  Optional PREDICATE filters
`org-rolodex-all'."
  (let ((contacts (org-rolodex-all predicate)))
    (unless contacts
      (user-error "No contacts found"))
    (let ((cand-table (make-hash-table :test #'equal))
          (ann-table (make-hash-table :test #'equal))
          (candidates nil))
      (dolist (contact contacts)
        (let* ((base (org-rolodex--format-contact-label contact))
               (cand (org-rolodex--unique-candidate
                      base (org-rolodex-contact-file contact) cand-table))
               (ann (or (cdar (org-rolodex-contact-emails contact))
                        (cdar (org-rolodex-contact-phones contact))
                        "")))
          (puthash cand contact cand-table)
          (puthash cand ann ann-table)
          (push cand candidates)))
      (org-rolodex--completing-read
       (or prompt "Contact: ") 'org-rolodex-contact
       'org-rolodex--contact-history
       (nreverse candidates) cand-table ann-table))))

(defun org-rolodex--read-field (prompt category accessor history-var
                                       empty-message &optional predicate)
  "Prompt for a contact field via completion and return a 3-key plist.
PROMPT is the minibuffer prompt.  CATEGORY is the completion metadata
category symbol.  ACCESSOR extracts `((LABEL . VALUE) ...)' from each
contact.  HISTORY-VAR names the history variable.  EMPTY-MESSAGE is
signaled when no entries match.  Optional PREDICATE filters
`org-rolodex-all'.

Returns `(:contact CONTACT :label LABEL :value STRING)'."
  (let ((cand-table (make-hash-table :test #'equal))
        (ann-table (make-hash-table :test #'equal))
        (candidates nil))
    (dolist (contact (org-rolodex-all predicate))
      (let ((prefix (org-rolodex--format-contact-label contact))
            (file (org-rolodex-contact-file contact)))
        (dolist (entry (funcall accessor contact))
          (let* ((label (car entry))
                 (value (cdr entry))
                 (cand (org-rolodex--unique-candidate
                        (format "%s: %s" prefix value) file cand-table)))
            (puthash cand (list :contact contact :label label :value value)
                     cand-table)
            (puthash cand (or label "") ann-table)
            (push cand candidates)))))
    (unless candidates
      (user-error "%s" empty-message))
    (org-rolodex--completing-read
     prompt category history-var (nreverse candidates) cand-table ann-table)))

(defun org-rolodex-read-email (&optional prompt predicate)
  "Prompt for a contact email and return `(:contact C :label L :value V)'.
PROMPT defaults to `\"Email: \"'.  Optional PREDICATE filters
`org-rolodex-all'."
  (org-rolodex--read-field (or prompt "Email: ")
                           'org-rolodex-email
                           #'org-rolodex-contact-emails
                           'org-rolodex--email-history
                           "No contact emails found"
                           predicate))

(defun org-rolodex-read-phone (&optional prompt predicate)
  "Prompt for a contact phone and return `(:contact C :label L :value V)'.
PROMPT defaults to `\"Phone: \"'.  Optional PREDICATE filters
`org-rolodex-all'."
  (org-rolodex--read-field (or prompt "Phone: ")
                           'org-rolodex-phone
                           #'org-rolodex-contact-phones
                           'org-rolodex--phone-history
                           "No contact phone numbers found"
                           predicate))

(defun org-rolodex-read-address (&optional prompt predicate)
  "Prompt for a contact address and return `(:contact C :label L :value V)'.
PROMPT defaults to `\"Address: \"'.  Optional PREDICATE filters
`org-rolodex-all'."
  (org-rolodex--read-field (or prompt "Address: ")
                           'org-rolodex-address
                           #'org-rolodex-contact-addresses
                           'org-rolodex--address-history
                           "No contact addresses found"
                           predicate))

(defun org-rolodex-visit (contact)
  "Visit the Org file and entry position for CONTACT.
Opens the file via `pop-to-buffer-same-window', verifies `:ID:' when
present to recover from line drift, widens when necessary, and reveals
folded Org headings."
  (let ((file (org-rolodex-contact-file contact)))
    (unless (and (stringp file) (not (string-empty-p file)))
      (user-error "Contact has no associated file"))
    (pop-to-buffer-same-window (find-file-noselect file))
    (push-mark)
    (let* ((raw-pos (or (org-rolodex-contact-pos contact) 1))
           (id (org-rolodex-contact-id contact))
           (id-re (when id
                    (concat "^[ \t]*:ID:[ \t]+" (regexp-quote id) "[ \t]*$"))))
      (when (or (< raw-pos (point-min)) (> raw-pos (point-max)))
        (widen))
      (let ((target (max (point-min) (min (point-max) raw-pos))))
        (when (and id-re
                   (not (when-let* ((bounds (org-rolodex--entry-drawer-bounds-at
                                             target)))
                          (save-excursion
                            (goto-char (car bounds))
                            (let ((case-fold-search t))
                              (re-search-forward id-re (cdr bounds) t))))))
          (widen)
          (save-excursion
            (goto-char (point-min))
            (let ((case-fold-search t))
              (when (re-search-forward id-re nil t)
                (let ((id-pos (match-beginning 0)))
                  (setq target
                        (or (when-let* ((hpos (and (re-search-backward "^\\*+ " nil t)
                                                   (match-beginning 0)))
                                        (bounds (org-rolodex--entry-drawer-bounds-at
                                                 hpos)))
                              (when (<= (car bounds) id-pos (cdr bounds))
                                hpos))
                            (point-min))))))))
        (goto-char (max (point-min) (min (point-max) target))))
      (when (and (derived-mode-p 'org-mode)
                 (> (org-rolodex-contact-level contact) 0))
        (when (fboundp 'org-fold-show-context)
          (org-fold-show-context 'canonical))
        (when (fboundp 'org-fold-show-entry)
          (org-fold-show-entry))))))

;;;###autoload
(defun org-rolodex-find ()
  "Prompt for a contact and visit its Org entry."
  (interactive)
  (org-rolodex-visit (org-rolodex-read-contact "Find contact: ")))

;;;###autoload
(defun org-rolodex-copy-email ()
  "Prompt for a contact email address and copy it to the kill ring."
  (interactive)
  (let ((value (plist-get (org-rolodex-read-email) :value)))
    (kill-new value)
    (message "Copied email: %s" value)
    value))

;;;###autoload
(defun org-rolodex-copy-phone ()
  "Prompt for a contact phone number and copy it to the kill ring."
  (interactive)
  (let ((value (plist-get (org-rolodex-read-phone) :value)))
    (kill-new value)
    (message "Copied phone: %s" value)
    value))

;;;###autoload
(defun org-rolodex-copy-address ()
  "Prompt for a contact mailing address and copy it to the kill ring."
  (interactive)
  (let ((value (plist-get (org-rolodex-read-address) :value)))
    (kill-new value)
    (message "Copied address: %s" value)
    value))

;;; Pure validation

(defun org-rolodex--valid-email-p (string)
  "Return non-nil if STRING is a valid strict `local@domain' email address.
Rejects whitespace, angle-bracket wrappers, leading, trailing, or
consecutive local-part dots, and missing or invalid TLDs."
  (let ((case-fold-search nil))
    (when (and (stringp string)
               (string-match
                (concat "\\`\\([A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+"
                        "\\(?:\\.[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+\\)*\\)"
                        "@\\([^ \t\r\n<>@]+\\)\\'")
                string))
      (let* ((local (match-string 1 string))
             (domain (match-string 2 string))
             (labels (split-string domain "\\.")))
        (and (<= (length local) 64)
             (<= 3 (length domain) 253)
             (cdr labels)
             (cl-every
              (lambda (lbl)
                (and (<= 1 (length lbl) 63)
                     (string-match-p
                      "\\`[A-Za-z0-9]\\(?:[A-Za-z0-9-]*[A-Za-z0-9]\\)?\\'"
                      lbl)))
              labels)
             (string-match-p
              "\\`\\(?:[A-Za-z]\\{2,\\}\\|xn--[A-Za-z0-9]\\{2,\\}\\)\\'"
              (car (last labels))))))))

(defun org-rolodex--parse-phone (string)
  "Validate STRING as a phone number and return its normalized key, or nil.
Preserves a leading `+' and any numeric extension after a separator so
international numbers and distinct extensions never collide."
  (when (and (stringp string) (not (string-empty-p string)))
    (let ((core string)
          (ext nil))
      (when (let ((case-fold-search t))
              (string-match
               "\\`\\(.*?\\)[ \t,;]+\\(?:ext\\.?\\|x\\)[ \t.]*\\(.*\\)\\'"
               string))
        (setq core (org-rolodex--ascii-trim (match-string 1 string))
              ext (org-rolodex--ascii-trim (match-string 2 string)))
        (unless (string-match-p "\\`[0-9]+\\'" ext)
          (setq core "")))
      (when (and (string-match-p "\\`\\+?[-0-9(). \t]+\\'" core)
                 (cl-loop with depth = 0 and prev = nil
                          for ch across core
                          if (= ch ?\() do (cl-incf depth)
                          else if (= ch ?\)) do
                            (when (or (<= depth 0) (eql prev ?\())
                              (cl-return nil))
                            (cl-decf depth)
                          do (setq prev ch)
                          finally (return (zerop depth))))
        (let ((digits (replace-regexp-in-string "[^0-9]" "" core)))
          (when (<= 3 (length digits) 15)
            (concat (when (string-prefix-p "+" core) "+")
                    digits
                    (when ext (concat ";ext=" ext)))))))))

(defun org-rolodex--valid-url-p (string)
  "Return non-nil if STRING is a valid RFC 3986 URI.
Rejects whitespace and requires a valid scheme plus a valid host for
`http', `https', and `//' authority URIs."
  (let ((case-fold-search nil))
    (when (and (stringp string)
               (not (string-match-p "[ \t\r\n]" string))
               (string-match "\\`\\([A-Za-z][A-Za-z0-9+.-]*\\):\\(.+\\)\\'"
                             string))
      (let ((scheme (downcase (match-string 1 string)))
            (rest (match-string 2 string)))
        (if (not (or (member scheme '("http" "https"))
                     (string-prefix-p "//" rest)))
            t
          (when (string-match "\\`//\\(?:[^/?#@]*@\\)?\\([^/?#]+\\)" rest)
            (let ((hostport (match-string 1 rest)))
              (or (string-match-p
                   "\\`\\[[0-9A-Fa-f:.]+\\]\\(?::[0-9]+\\)?\\'" hostport)
                  (and (string-match "\\`\\([^:]+\\)\\(?::[0-9]+\\)?\\'"
                                     hostport)
                       (let ((host (match-string 1 hostport)))
                         (and (not (string-search ".." host))
                              (string-match-p
                               "\\`[A-Za-z0-9]\\(?:[A-Za-z0-9.-]*[A-Za-z0-9]\\)?\\'"
                               host))))))))))))

(defun org-rolodex--normalize-today (&optional today)
  "Normalize TODAY into a `YYYY-MM-DD' string."
  (cond
   ((null today) (format-time-string "%Y-%m-%d"))
   ((stringp today) today)
   (t (format-time-string "%Y-%m-%d" today))))

(defun org-rolodex--filter-and-sort-diagnostics (diagnostics)
  "Filter `org-rolodex-ignored-diagnostics' and sort DIAGNOSTICS."
  (cl-flet ((key (d)
              (list (or (org-rolodex-diagnostic-file d) "")
                    (or (org-rolodex-diagnostic-pos d) 0)
                    (if (eq (org-rolodex-diagnostic-severity d) 'error) 0 1)
                    (symbol-name (org-rolodex-diagnostic-code d))
                    (or (org-rolodex-diagnostic-field d) "")
                    (org-rolodex-diagnostic-message d))))
    (sort (cl-remove-if
           (lambda (d)
             (memq (org-rolodex-diagnostic-code d)
                   org-rolodex-ignored-diagnostics))
           diagnostics)
          (lambda (a b)
            (cl-loop for va in (key a)
                     for vb in (key b)
                     unless (equal va vb)
                     return (if (integerp va) (< va vb) (string< va vb)))))))

(defun org-rolodex--contact-property-p (key)
  "Return non-nil if Org property KEY belongs to the `org-rolodex' schema."
  (or (org-rolodex--key-eq-p key "ID")
      (org-rolodex--key-eq-p key org-rolodex-birthday-property)
      (org-rolodex--key-eq-p key org-rolodex-aliases-property)
      (cl-some (lambda (base)
                 (org-rolodex--parse-key-label key base))
               (list org-rolodex-email-property
                     org-rolodex-phone-property
                     org-rolodex-address-property
                     org-rolodex-url-property))))

(defun org-rolodex--validate-contact-raw (contact today-str
                                                  &optional email-map phone-map)
  "Return unfiltered validation diagnostics for CONTACT against TODAY-STR.
When EMAIL-MAP or PHONE-MAP are non-nil hash tables, record each
contact\\='s unique normalized emails and phones into them."
  (let* ((file (org-rolodex-contact-file contact))
         (pos (org-rolodex-contact-pos contact))
         (raw-props (org-rolodex-contact-properties contact))
         ;; Synthesize property pairs when a contact was built via
         ;; `org-rolodex-contact-create' without raw `:properties';
         ;; `raw-props' gates `property-duplicate-key' below.
         (props (or raw-props
                    (append
                     (mapcar (lambda (e)
                               (cons org-rolodex-email-property (cdr e)))
                             (org-rolodex-contact-emails contact))
                     (mapcar (lambda (p)
                               (cons org-rolodex-phone-property (cdr p)))
                             (org-rolodex-contact-phones contact))
                     (mapcar (lambda (u)
                               (cons org-rolodex-url-property (cdr u)))
                             (org-rolodex-contact-urls contact))
                     (when-let* ((b (org-rolodex-contact-birthday contact)))
                       (list (cons org-rolodex-birthday-property b))))))
         (diags nil)
         (seen-keys (make-hash-table :test #'equal))
         (seen-emails (make-hash-table :test #'equal))
         (seen-phones (make-hash-table :test #'equal))
         (checked-birthday-prop nil))
    (cl-labels ((emit (severity code field msg)
                  (push (org-rolodex-diagnostic-create
                         :severity severity :code code :field field
                         :message msg :file file :line nil :pos pos)
                        diags))
                (check-birthday (key val)
                  (if-let* ((parsed (org-rolodex-parse-birthday val)))
                      (progn
                        (when (and (string-prefix-p "<" val)
                                   (string-suffix-p ">" val))
                          (emit 'warning 'birthday-active-timestamp key
                                (format "Birthday %s uses an active Org timestamp"
                                        val)))
                        (when (and (not (string-prefix-p "--" parsed))
                                   (string> parsed today-str))
                          (emit 'warning 'birthday-future-date key
                                (format "Birthday %s is in the future" parsed))))
                    (emit 'error 'birthday-invalid-date key
                          (format "Invalid birthday %S" val)))))
      (let ((raw-name (org-rolodex-contact-name contact)))
        (when (or (null raw-name)
                  (string-empty-p (org-rolodex--ascii-trim raw-name)))
          (emit 'warning 'name-missing nil "Contact is missing a name")))
      (dolist (pair props)
        (let* ((key (upcase (car pair)))
               (contact-prop-p (org-rolodex--contact-property-p key))
               (val (cdr pair))
               (trimmed (org-rolodex--ascii-trim val))
               (inv-ch (when (and (stringp val)
                                  (string-match
                                   org-rolodex--invisible-char-regexp val))
                         (aref val (match-beginning 0))))
               (visible (if inv-ch
                            (org-rolodex--ascii-trim
                             (replace-regexp-in-string
                              org-rolodex--invisible-char-regexp "" val))
                          trimmed)))
          (when contact-prop-p
            (when (and raw-props (gethash key seen-keys))
              (emit 'warning 'property-duplicate-key key
                    (format "Duplicate property key %s" key)))
            (puthash key t seen-keys)
            (when (string-suffix-p "+" key)
              (emit 'warning 'property-plus-continuation key
                    (format "Property %s uses `+` continuation syntax" key))))
          (when inv-ch
            (emit 'error 'property-invisible-char key
                  (format "Property %s contains invisible character U+%04X"
                          key inv-ch)))
          (if (string-empty-p trimmed)
              (when contact-prop-p
                (emit 'error 'property-empty key
                      (format "Property %s is empty" key)))
            ;; Skip secondary syntax noise when only invisible chars existed.
            (unless (string-empty-p visible)
              (cond
               ((org-rolodex--key-eq-p key org-rolodex-aliases-property)
                (condition-case nil
                    (split-string-and-unquote visible)
                  (error
                   (emit 'error 'alias-unbalanced-quotes key
                         (format "Unbalanced quotes in %s" key)))))
               ((org-rolodex--key-eq-p key org-rolodex-birthday-property)
                (setq checked-birthday-prop t)
                (check-birthday key visible))
               ((org-rolodex--parse-key-label key org-rolodex-email-property)
                (if (not (org-rolodex--valid-email-p visible))
                    (emit 'error 'email-invalid-syntax key
                          (format "Invalid email address %S" visible))
                  (let ((norm (downcase visible)))
                    (if (gethash norm seen-emails)
                        (emit 'warning 'email-duplicate key
                              (format "Duplicate email %s on contact" visible))
                      (puthash norm t seen-emails)
                      (when email-map
                        (push (cons contact key) (gethash norm email-map)))))))
               ((org-rolodex--parse-key-label key org-rolodex-phone-property)
                (if-let* ((norm (org-rolodex--parse-phone visible)))
                    (if (gethash norm seen-phones)
                        (emit 'warning 'phone-duplicate key
                              (format "Duplicate phone number %s on contact"
                                      visible))
                      (puthash norm t seen-phones)
                      (when phone-map
                        (push (cons contact key) (gethash norm phone-map))))
                  (emit 'error 'phone-invalid-syntax key
                        (format "Invalid phone number %S" visible))))
               ((org-rolodex--parse-key-label key org-rolodex-url-property)
                (unless (org-rolodex--valid-url-p visible)
                  (emit 'error 'url-invalid-syntax key
                        (format "Invalid URL %S" visible)))))))))
      (when (and (not checked-birthday-prop)
                 (org-rolodex-contact-birthday contact))
        (check-birthday org-rolodex-birthday-property
                        (org-rolodex-contact-birthday contact))))
    diags))

(defun org-rolodex-validate-contact (contact &optional today)
  "Validate a single CONTACT purely and return sorted diagnostics.
Optional TODAY overrides the reference date (`YYYY-MM-DD' string or
Emacs time value) for `birthday-future-date' checks.  Performs zero disk
or buffer I/O; returned diagnostics have `line' set to nil."
  (org-rolodex--filter-and-sort-diagnostics
   (org-rolodex--validate-contact-raw
    contact (org-rolodex--normalize-today today))))

(defun org-rolodex-validate-all (contacts &optional today)
  "Validate CONTACTS purely (per-contact and cross-contact) and return diagnostics.
Optional TODAY overrides the reference date (`YYYY-MM-DD' string or
Emacs time value).  Checks duplicate `:ID:', emails, and phones across
distinct contacts without performing any disk or buffer I/O."
  (let ((today-str (org-rolodex--normalize-today today))
        (diags nil)
        (id-map (make-hash-table :test #'equal))
        (email-map (make-hash-table :test #'equal))
        (phone-map (make-hash-table :test #'equal)))
    (dolist (contact contacts)
      (setq diags (nconc diags
                         (org-rolodex--validate-contact-raw
                          contact today-str email-map phone-map)))
      (let ((id (org-rolodex-contact-id contact)))
        (when (and (stringp id) (not (string-empty-p id)))
          (push (cons contact "ID") (gethash id id-map)))))
    (pcase-dolist (`(,table ,severity ,code ,fmt)
                   (list (list id-map 'error 'id-duplicate
                               "Duplicate :ID: %s shared by %d contacts")
                         (list email-map 'warning 'email-duplicate-across-contacts
                               "Email %s is shared by %d contacts")
                         (list phone-map 'warning 'phone-duplicate-across-contacts
                               "Phone %s is shared by %d contacts")))
      (maphash
       (lambda (val group)
         (when (cdr group)
           (let ((count (length group)))
             (pcase-dolist (`(,contact . ,field) group)
               (push (org-rolodex-diagnostic-create
                      :severity severity :code code :field field
                      :message (format fmt val count)
                      :file (org-rolodex-contact-file contact)
                      :line nil
                      :pos (org-rolodex-contact-pos contact))
                     diags)))))
       table))
    (org-rolodex--filter-and-sort-diagnostics diags)))

;;; Diagnostic line resolution and check UI

(defun org-rolodex--line-for-diagnostic-in-buffer (diag)
  "Resolve 1-based line number for DIAG inside the current buffer."
  (save-excursion
    (save-restriction
      (widen)
      (let* ((raw-pos (or (org-rolodex-diagnostic-pos diag) (point-min)))
             (entry-pos (max (point-min) (min (point-max) raw-pos))))
        (or (when-let* ((field (org-rolodex-diagnostic-field diag))
                        (bounds (org-rolodex--entry-drawer-bounds-at entry-pos)))
              (let ((case-fold-search t)
                    (re (concat "^[ \t]*:" (regexp-quote field) ":")))
                (goto-char (car bounds))
                (when (re-search-forward re (cdr bounds) t)
                  ;; For duplicate keys, jump to the second occurrence.
                  (when (eq (org-rolodex-diagnostic-code diag)
                            'property-duplicate-key)
                    (re-search-forward re (cdr bounds) t))
                  (line-number-at-pos (match-beginning 0) t))))
            (line-number-at-pos entry-pos t))))))

(defun org-rolodex--resolve-diagnostic-lines (diagnostics &optional buffer)
  "Return a copy of DIAGNOSTICS with 1-based `line' numbers populated.
Prefers BUFFER when live and matching, then any open buffer visiting the
diagnostic\\='s file, then the file on disk.  Falls back to line 1 when
source text is unavailable."
  (let* ((live-buf (and (bufferp buffer) (buffer-live-p buffer) buffer))
         (buf-file (when live-buf
                     (with-current-buffer live-buf
                       (when-let* ((bfn (buffer-file-name (buffer-base-buffer))))
                         (file-truename (expand-file-name bfn))))))
         (cached-file nil)
         (temp-buf nil)
         (resolved nil))
    (unwind-protect
        (dolist (diag diagnostics)
          (let ((line (org-rolodex-diagnostic-line diag)))
            (unless (integerp line)
              (let* ((file (org-rolodex-diagnostic-file diag))
                     (source-buf
                      (cond
                       ((and live-buf (or (null file) (equal file buf-file)))
                        live-buf)
                       ((and (stringp file) (find-buffer-visiting file)))
                       ((and (stringp file) (file-readable-p file))
                        (if (and (equal file cached-file)
                                 (buffer-live-p temp-buf))
                            temp-buf
                          (unless (buffer-live-p temp-buf)
                            (setq temp-buf
                                  (generate-new-buffer
                                   " *org-rolodex-lines*")))
                          (with-current-buffer temp-buf
                            (setq-local buffer-undo-list t)
                            (erase-buffer)
                            (condition-case nil
                                (progn
                                  (insert-file-contents file)
                                  (setq cached-file file)
                                  temp-buf)
                              (file-error
                               (setq cached-file nil)
                               nil)))))
                       (t nil))))
                (setq line
                      (if (and source-buf (buffer-live-p source-buf))
                          (with-current-buffer source-buf
                            (org-rolodex--line-for-diagnostic-in-buffer diag))
                        1))))
            (push (org-rolodex-diagnostic-create
                   :severity (org-rolodex-diagnostic-severity diag)
                   :code (org-rolodex-diagnostic-code diag)
                   :field (org-rolodex-diagnostic-field diag)
                   :message (org-rolodex-diagnostic-message diag)
                   :file (org-rolodex-diagnostic-file diag)
                   :line (or line 1)
                   :pos (org-rolodex-diagnostic-pos diag))
                  resolved)))
      (when (buffer-live-p temp-buf)
        (kill-buffer temp-buf)))
    (nreverse resolved)))

(defun org-rolodex--format-diagnostic (diag &optional fallback-file)
  "Format DIAG as a compilation-compatible line.
Uses FALLBACK-FILE when DIAG has no `file'."
  (format "%s:%d: %s [%s]: %s"
          (or (org-rolodex-diagnostic-file diag) fallback-file "<buffer>")
          (or (org-rolodex-diagnostic-line diag) 1)
          (org-rolodex-diagnostic-severity diag)
          (org-rolodex-diagnostic-code diag)
          (org-rolodex-diagnostic-message diag)))

(defvar-local org-rolodex-check--rerun-function nil
  "Zero-argument function that refreshes the current check buffer.")

(defun org-rolodex-check--revert (_ignore-auto _noconfirm)
  "Re-run the check associated with the current `*org-rolodex-check*' buffer."
  (if (functionp org-rolodex-check--rerun-function)
      (funcall org-rolodex-check--rerun-function)
    (org-rolodex-check)))

;;;###autoload
(define-derived-mode org-rolodex-check-mode compilation-mode "Rolodex-Check"
  "Major mode for viewing `org-rolodex' validation diagnostics."
  (setq-local compilation-error-regexp-alist '(org-rolodex-check))
  ;; Group 4 matches "warning"; nil falls back to compilation error severity.
  (setq-local compilation-error-regexp-alist-alist
              (list (list 'org-rolodex-check
                          org-rolodex-check--error-regexp
                          1 2 nil '(4))))
  (setq-local revert-buffer-function #'org-rolodex-check--revert))

;; Remap `recompile' so vanilla `g' and Evil/Doom `gr' both run `revert-buffer'.
(define-key org-rolodex-check-mode-map [remap recompile] #'revert-buffer)

(defun org-rolodex--display-check-buffer (diagnostics rerun-fn header
                                                      &optional fallback-file)
  "Render DIAGNOSTICS into `*org-rolodex-check*' and display it.
RERUN-FN is called on buffer revert.  HEADER is shown on line 1.
FALLBACK-FILE is used for diagnostics without a file path."
  (let* ((buf (get-buffer-create "*org-rolodex-check*"))
         (errors (cl-count 'error diagnostics
                           :key #'org-rolodex-diagnostic-severity))
         (warnings (cl-count 'warning diagnostics
                             :key #'org-rolodex-diagnostic-severity)))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert header "\n\n")
        (if (null diagnostics)
            (insert "No issues found.\n")
          (dolist (diag diagnostics)
            (insert (org-rolodex--format-diagnostic diag fallback-file) "\n")))
        (insert (format "\nFinished: %d error(s), %d warning(s)\n"
                        errors warnings)))
      (org-rolodex-check-mode)
      (setq-local org-rolodex-check--rerun-function rerun-fn)
      (goto-char (point-min)))
    (setq next-error-last-buffer buf)
    (pop-to-buffer buf)
    diagnostics))

;;;###autoload
(defun org-rolodex-check ()
  "Validate all contacts and display diagnostics in `*org-rolodex-check*'."
  (interactive)
  (let* ((contacts (org-rolodex-all))
         (diags (org-rolodex--resolve-diagnostic-lines
                 (org-rolodex-validate-all contacts))))
    (org-rolodex--display-check-buffer
     diags
     #'org-rolodex-check
     (format "org-rolodex-check: %d contact(s)" (length contacts)))))

;;;###autoload
(defun org-rolodex-check-buffer (&optional buffer)
  "Validate contacts in BUFFER (defaulting to current buffer)."
  (interactive)
  (let* ((target (or buffer (current-buffer)))
         (contacts (with-current-buffer target
                     (org-rolodex-parse-buffer)))
         (diags (org-rolodex--resolve-diagnostic-lines
                 (org-rolodex-validate-all contacts)
                 target)))
    (org-rolodex--display-check-buffer
     diags
     (lambda ()
       (if (buffer-live-p target)
           (org-rolodex-check-buffer target)
         (user-error "Target buffer is no longer live")))
     (format "org-rolodex-check-buffer: %s (%d contact(s))"
             (buffer-name target) (length contacts))
     (buffer-name target))))

;;;###autoload
(defun org-rolodex-check-batch (&optional contacts today)
  "Validate CONTACTS (defaulting to `org-rolodex-all') and print diagnostics.
Optional TODAY overrides the reference date for `birthday-future-date'.
Prints each diagnostic line to `standard-output' and returns the integer
error count without exiting Emacs."
  (let ((diags (org-rolodex--resolve-diagnostic-lines
                (org-rolodex-validate-all (or contacts (org-rolodex-all))
                                          today))))
    (dolist (diag diags)
      (princ (concat (org-rolodex--format-diagnostic diag) "\n")))
    (cl-count 'error diags :key #'org-rolodex-diagnostic-severity)))

;;;###autoload
(defun org-rolodex-check-batch-and-exit ()
  "Run `org-rolodex-check-batch' and exit Emacs with status 1 on errors."
  (let ((errors (org-rolodex-check-batch)))
    (kill-emacs (if (> errors 0) 1 0))))

(provide 'org-rolodex)

;;; org-rolodex.el ends here
