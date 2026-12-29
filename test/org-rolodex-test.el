;;; org-rolodex-test.el --- Core tests for org-rolodex -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cash Prokop-Weaver
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Isolated ERT suite for `org-rolodex'.  Runs in its own `emacs --batch -Q'
;; process to verify that requiring `org-rolodex' loads neither `org',
;; `message', nor `org-mem'.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'org-rolodex)

(declare-function org-overview "org" ())

(defconst org-rolodex-test--features-after-require
  (list :org (featurep 'org)
        :message (featurep 'message)
        :org-mem (featurep 'org-mem))
  "Feature states captured immediately after requiring `org-rolodex'.")

;;; Isolation, structs, and derived accessors

(ert-deftest org-rolodex-test-zero-heavy-dependencies ()
  "Requiring `org-rolodex' loads neither `org', `message', nor `org-mem'."
  (should-not (plist-get org-rolodex-test--features-after-require :org))
  (should-not (plist-get org-rolodex-test--features-after-require :message))
  (should-not (plist-get org-rolodex-test--features-after-require :org-mem)))

(ert-deftest org-rolodex-test-structs-immutable ()
  "Contact and diagnostic structs expose read-only slots and no copier."
  (let ((c (org-rolodex-contact-create :name "Jane Doe"))
        (d (org-rolodex-diagnostic-create :severity 'error :code 'property-empty)))
    (should (org-rolodex-contact-p c))
    (should (org-rolodex-diagnostic-p d))
    (should-not (fboundp 'copy-org-rolodex-contact))
    (should-not (fboundp 'copy-org-rolodex-diagnostic))
    (should-error (eval '(setf (org-rolodex-contact-name c) "Other") t))
    (should-error (eval '(setf (org-rolodex-diagnostic-code d) 'other) t))))

(ert-deftest org-rolodex-test-derived-accessors ()
  "Derived accessors handle fallback display names, aliases, and properties."
  (let ((named (org-rolodex-contact-create
                :name "Jane Doe"
                :file "/tmp/jane.org"
                :aliases '("Janie" "Jane Doe" "")
                :properties '(("COMPANY" . "Acme") ("EMPTY_KEY" . ""))))
        (untitled (org-rolodex-contact-create :file "/tmp/alice-smith.org"))
        (bare (org-rolodex-contact-create :aliases '("Anon"))))
    (should (equal (org-rolodex-contact-display-name named) "Jane Doe"))
    (should (equal (org-rolodex-contact-display-name untitled) "alice-smith"))
    (should (equal (org-rolodex-contact-display-name bare) ""))
    (should (equal (org-rolodex-contact-names named) '("Jane Doe" "Janie")))
    (should (equal (org-rolodex-contact-names bare) '("Anon")))
    (should (equal (org-rolodex-contact-property named "company") "Acme"))
    (should (equal (org-rolodex-contact-property named "COMPANY") "Acme"))
    (should (equal (org-rolodex-contact-property named "empty_key") ""))
    (should-not (org-rolodex-contact-property named "missing"))))

;;; Key-suffix, filetags, and birthday parsers

(ert-deftest org-rolodex-test-parse-key-label ()
  "Key-suffix parser accepts strict underscore labels and rejects malformed ones."
  (should (equal (org-rolodex--parse-key-label "EMAIL" "EMAIL") '(t . nil)))
  (should (equal (org-rolodex--parse-key-label "EMAIL_2" "EMAIL") '(t . nil)))
  (should (equal (org-rolodex--parse-key-label "EMAIL_WORK" "EMAIL") '(t . "Work")))
  (should (equal (org-rolodex--parse-key-label "EMAIL_WORK_2" "EMAIL") '(t . "Work")))
  (should (equal (org-rolodex--parse-key-label "PHONE_CELL_WORK" "PHONE")
                 '(t . "Cell Work")))
  (should (equal (org-rolodex--parse-key-label "PHONE_CELL_WORK_3" "PHONE")
                 '(t . "Cell Work")))
  (should (equal (org-rolodex--parse-key-label "EMAIL+" "EMAIL") '(t . nil)))
  (should (equal (org-rolodex--parse-key-label "EMAIL_WORK+" "EMAIL") '(t . "Work")))
  ;; Malformed or unrelated keys must not match.
  (should-not (org-rolodex--parse-key-label "EMAIL_" "EMAIL"))
  (should-not (org-rolodex--parse-key-label "EMAIL_WORK_" "EMAIL"))
  (should-not (org-rolodex--parse-key-label "EMAIL_WORK__2" "EMAIL"))
  (should-not (org-rolodex--parse-key-label "EMAIL__WORK" "EMAIL"))
  (should-not (org-rolodex--parse-key-label "EMAIL_2_WORK" "EMAIL"))
  (should-not (org-rolodex--parse-key-label "EMAIL++" "EMAIL"))
  (should-not (org-rolodex--parse-key-label "EMAILER" "EMAIL")))

(ert-deftest org-rolodex-test-parse-filetags ()
  "Filetags parser handles colon, space, multi-line, and trailing whitespace."
  (should (equal (org-rolodex--parse-filetags ":contact:family:   ")
                 '("contact" "family")))
  (should (equal (org-rolodex--parse-filetags "contact person")
                 '("contact" "person")))
  (should (equal (org-rolodex--parse-filetags '(":person:" "contact :person:"))
                 '("person" "contact")))
  (should-not (org-rolodex--parse-filetags "   ")))

(ert-deftest org-rolodex-test-parse-birthday ()
  "Birthday parser validates pure Gregorian dates and rejects invalid inputs."
  (should (equal (org-rolodex-parse-birthday "[1990-05-12]") "1990-05-12"))
  (should (equal (org-rolodex-parse-birthday "[1990-05-12 Sat]") "1990-05-12"))
  (should (equal (org-rolodex-parse-birthday "[1990-05-12 Sat 08:30]") "1990-05-12"))
  (should (equal (org-rolodex-parse-birthday "[1990-05-12 08:30]") "1990-05-12"))
  (should (equal (org-rolodex-parse-birthday "[1990-05-12 火]") "1990-05-12"))
  (should (equal (org-rolodex-parse-birthday "<1990-05-12 Sat>") "1990-05-12"))
  (should (equal (org-rolodex-parse-birthday "1990-05-12") "1990-05-12"))
  (should (equal (org-rolodex-parse-birthday "--05-12") "--05-12"))
  (should (equal (org-rolodex-parse-birthday "--02-29") "--02-29"))
  (should (equal (org-rolodex-parse-birthday "2000-02-29") "2000-02-29"))
  (should (equal (org-rolodex-parse-birthday "2024-02-29") "2024-02-29"))
  ;; Reject invalid leap days, year 0, mismatched brackets, bad times, repeaters.
  (should-not (org-rolodex-parse-birthday "1900-02-29"))
  (should-not (org-rolodex-parse-birthday "1990-02-29"))
  (should-not (org-rolodex-parse-birthday "--02-30"))
  (should-not (org-rolodex-parse-birthday "0000-01-01"))
  (should-not (org-rolodex-parse-birthday "[1990-05-12 Sat +1y]"))
  (should-not (org-rolodex-parse-birthday "<1990-05-12 +1y>"))
  (should-not (org-rolodex-parse-birthday "[1990-05-12>"))
  (should-not (org-rolodex-parse-birthday "[1990-05-12 Sat 25:00]")))

;;; Pure Org entry and buffer parsing

(ert-deftest org-rolodex-test-parse-entry-normalization ()
  "Entry parser normalizes properties, preserves order, and tolerates bad quotes."
  (let* ((input-props (list (cons "id" "  ")
                            (cons "email" "jane@personal.example")
                            (cons "email_work+" "jane@work.example")
                            (cons "phone_cell" "+1-555-0100")
                            (cons "roam_aliases" "\"Janie\" \"Jane D\"")
                            (cons "nil_key" nil)
                            (cons "zwsp" "ok\u200b")))
         (c (org-rolodex-parse-entry
             :file "/tmp/jane.org"
             :pos 1
             :level 0
             :name "  Jane Doe  "
             :tags '("contact" "contact" "family")
             :properties input-props)))
    (should-not (org-rolodex-contact-id c))
    (should (equal (org-rolodex-contact-name c) "Jane Doe"))
    (should (equal (org-rolodex-contact-aliases c) '("Janie" "Jane D")))
    (should (equal (org-rolodex-contact-tags c) '("contact" "family")))
    (should (equal (org-rolodex-contact-emails c)
                   '((nil . "jane@personal.example")
                     ("Work" . "jane@work.example"))))
    (should (equal (org-rolodex-contact-phones c) '(("Cell" . "+1-555-0100"))))
    (should (equal (org-rolodex-contact-property c "NIL_KEY") ""))
    ;; Preserves invisible char U+200B for validator to catch.
    (should (equal (org-rolodex-contact-property c "ZWSP") "ok\u200b"))
    ;; Unbalanced aliases do not throw during parsing.
    (let ((bad (org-rolodex-parse-entry
                :name "Bad Alias"
                :properties '(("ROAM_ALIASES" . "\"Unclosed")))))
      (should-not (org-rolodex-contact-aliases bad)))))

(ert-deftest org-rolodex-test-parse-buffer-level0-and-headings ()
  "Buffer parser handles level-0 drawers, verbatim blocks, and Org heading rules."
  (with-temp-buffer
    (insert
     "# Leading comment\n"
     "\n"
     ":PROPERTIES:\n"
     ":ID: 00000000-0000-4000-8000-000000000001\n"
     ":ROAM_ALIASES: \"Janie\" Mom\n"
     ":EMAIL: jane@personal.example\n"
     ":EMAIL_WORK: jane@work.example\n"
     ":PHONE_CELL_WORK: +1-555-0101\n"
     ":ADDRESS_HOME: 123 Main St, Springfield, IL 62701\n"
     ":URL_WEB: https://janedoe.example\n"
     ":BIRTHDAY: [1990-05-12 Sat]\n"
     ":END:\n"
     "#+title: Jane Doe\n"
     "#+title: Ignored Second Title\n"
     "#+filetags: :person:\n"
     "#+filetags: contact family\n"
     "\n"
     "  #+begin_src org\n"
     "#+title: Fake Inside Block\n"
     "* Fake Heading :contact:\n"
     "  #+end_src\n"
     "\n"
     "*\tNot A Heading :contact:\n"
     "* Parent :contact:\n"
     "** Inherited Child Without Local Tag\n"
     ":PROPERTIES:\n"
     ":EMAIL: child@example.org\n"
     ":END:\n"
     "* IBM :contact:\n"
     "SCHEDULED: <2026-05-01 Fri>\n"
     ":PROPERTIES:\n"
     ":EMAIL: support@ibm.example\n"
     ":END:\n"
     "* TODO [#A] [[https://alice.example][Alice Smith]] [1/3] [50%] :contact:\n"
     ":PROPERTIES:\n"
     ":EMAIL: alice@example.org\n"
     ":END:\n"
     "* :contact:\n"
     "* BadTagNoSpace:contact:\n")
    (let ((contacts (org-rolodex-parse-buffer "/tmp/mixed.org")))
      (should (= (length contacts) 5))
      (let ((c0 (nth 0 contacts))
            (c1 (nth 1 contacts))
            (c2 (nth 2 contacts))
            (c3 (nth 3 contacts))
            (c4 (nth 4 contacts)))
        (should (= (org-rolodex-contact-level c0) 0))
        (should (equal (org-rolodex-contact-id c0)
                       "00000000-0000-4000-8000-000000000001"))
        (should (equal (org-rolodex-contact-name c0) "Jane Doe"))
        (should (equal (org-rolodex-contact-aliases c0) '("Janie" "Mom")))
        (should (equal (org-rolodex-contact-tags c0) '("person" "contact" "family")))
        (should (equal (org-rolodex-contact-birthday c0) "1990-05-12"))
        (should (equal (org-rolodex-contact-urls c0)
                       '(("Web" . "https://janedoe.example"))))
        (should (equal (org-rolodex-contact-name c1) "Parent"))
        ;; ALL-CAPS organization name must not be stripped as TODO.
        (should (equal (org-rolodex-contact-name c2) "IBM"))
        (should (equal (org-rolodex-contact-emails c2)
                       '((nil . "support@ibm.example"))))
        ;; Link description extracted, TODO/priority/stats cookies stripped.
        (should (equal (org-rolodex-contact-name c3) "Alice Smith"))
        ;; Bare `* :contact:' has nil name so `name-missing' fires cleanly.
        (should-not (org-rolodex-contact-name c4))
        (should (equal (org-rolodex-contact-tags c4) '("contact")))))))

(ert-deftest org-rolodex-test-parse-buffer-unclosed-drawer-and-block ()
  "Unclosed drawers and unclosed verbatim blocks never swallow following contacts."
  (with-temp-buffer
    (insert
     ":PROPERTIES:\n"
     ":ID: unclosed-level0\n"
     "#+title: Unclosed Level0\n"
     "#+filetags: :contact:\n"
     "\n"
     "#+begin_src org\n"
     "unclosed draft block\n"
     "* Broken Drawer :contact:\n"
     ":PROPERTIES:\n"
     ":EMAIL: broken@example.org\n"
     "* Recovered Contact :contact:\n"
     ":PROPERTIES:\n"
     ":EMAIL: recovered@example.org\n"
     ":END:\n")
    (let ((contacts (org-rolodex-parse-buffer "/tmp/unclosed.org")))
      (should (= (length contacts) 3))
      (should-not (org-rolodex-contact-id (nth 0 contacts)))
      (should (equal (org-rolodex-contact-name (nth 0 contacts))
                     "Unclosed Level0"))
      (should-not (org-rolodex-contact-emails (nth 1 contacts)))
      (should (equal (org-rolodex-contact-name (nth 2 contacts))
                     "Recovered Contact"))
      (should (equal (org-rolodex-contact-emails (nth 2 contacts))
                     '((nil . "recovered@example.org")))))))

(ert-deftest org-rolodex-test-parse-buffer-level0-drawer-after-title-ignored ()
  "A `:PROPERTIES:' drawer after `#+title:' is not parsed as a level-0 drawer."
  (with-temp-buffer
    (insert
     "#+title: Late Drawer\n"
     "#+filetags: :contact:\n"
     ":PROPERTIES:\n"
     ":EMAIL: late@example.org\n"
     ":END:\n")
    (let ((contacts (org-rolodex-parse-buffer "/tmp/late.org")))
      (should (= (length contacts) 1))
      (should-not (org-rolodex-contact-emails (car contacts))))))

;;; File source and scoped open-buffer overlay

(ert-deftest org-rolodex-test-source-files-and-open-buffer-scoping ()
  "File source scopes open buffers, skips hidden/excluded paths, and deduplicates."
  (let* ((tmp (make-temp-file "org-rolodex-test-" t))
         (in-dir (expand-file-name "contacts" tmp))
         (out-dir (expand-file-name "other" tmp))
         (hidden-dir (expand-file-name ".hidden" in-dir))
         (disk-file (expand-file-name "alice.org" in-dir))
         (open-file (expand-file-name "bob.org" in-dir))
         (clean-empty-open (expand-file-name "removed.org" in-dir))
         (excluded-file (expand-file-name "old_archive.org" in-dir))
         (dot-file (expand-file-name ".secret.org" in-dir))
         (hidden-sub-file (expand-file-name "hidden.org" hidden-dir))
         (out-file (expand-file-name "stranger.org" out-dir))
         (nonexistent (expand-file-name "does-not-exist.org" tmp))
         (open-bufs nil))
    (unwind-protect
        (progn
          (make-directory hidden-dir t)
          (make-directory out-dir t)
          (dolist (spec
                   (list
                    (cons disk-file
                          "#+title: Alice\n#+filetags: :contact:\n")
                    (cons open-file
                          "#+title: Bob Disk\n#+filetags: :contact:\n")
                    (cons clean-empty-open
                          "#+title: Removed Disk\n#+filetags: :contact:\n")
                    (cons excluded-file
                          "#+title: Archived\n#+filetags: :contact:\n")
                    (cons dot-file
                          "#+title: DotFile\n#+filetags: :contact:\n")
                    (cons hidden-sub-file
                          "#+title: HiddenDir\n#+filetags: :contact:\n")
                    (cons out-file
                          "#+title: OutOfScope\n#+filetags: :contact:\n")))
            (with-temp-file (car spec)
              (insert (cdr spec))))
          ;; Simulate open org-mode buffers without loading real `org' yet.
          (cl-letf (((symbol-function 'derived-mode-p)
                     (lambda (&rest modes) (memq 'org-mode modes))))
            (let ((b1 (find-file-noselect open-file))
                  (b2 (find-file-noselect clean-empty-open))
                  (b3 (find-file-noselect out-file)))
              (setq open-bufs (list b1 b2 b3))
              (with-current-buffer b1
                (erase-buffer)
                (insert "#+title: Bob Unsaved\n#+filetags: :contact:\n"))
              ;; Unsaved removal of contact tag must suppress stale disk copy.
              (with-current-buffer b2
                (erase-buffer)
                (insert "#+title: Removed Live\n"))
              ;; Pass overlapping file + dir + nonexistent path to test dedup.
              (let* ((contacts (org-rolodex-source-files
                                (list in-dir disk-file nonexistent)))
                     (names (mapcar #'org-rolodex-contact-name contacts)))
                (should (equal (sort (copy-sequence names) #'string<)
                               '("Alice" "Bob Unsaved")))))))
      (dolist (b open-bufs)
        (when (buffer-live-p b)
          (with-current-buffer b (set-buffer-modified-p nil))
          (kill-buffer b)))
      (delete-directory tmp t))))

;;; Query, completion, and copy API

(ert-deftest org-rolodex-test-query-and-completion-metadata ()
  "Queries, collision-safe completion, metadata, and copy commands work cleanly."
  (let* ((c1 (org-rolodex-contact-create
              :id "id-1"
              :file "/tmp/alpha.org"
              :name "Jane Doe"
              :aliases '("Janie")
              :emails '(("Work" . "jane@work.example"))))
         (c2 (org-rolodex-contact-create
              :id "id-2"
              :file "/tmp/beta.org"
              :name "Jane Doe"
              :aliases '("Janie")
              :emails '(("Personal" . "jane@personal.example"))))
         (c3 (org-rolodex-contact-create
              :id "id-3"
              :file "/tmp/beta.org"
              :name "Jane Doe"
              :aliases '("Janie")
              :phones '(("Cell" . "+1-555-0100"))
              :addresses '(("Home" . "123 Main St, Springfield, IL 62701"))))
         (org-rolodex-source-function (lambda () (list c1 c2 c3)))
         (captured-table nil))
    (should (= (length (org-rolodex-all)) 3))
    (should (= (length (org-rolodex-all #'org-rolodex-contact-phones)) 1))
    (should (eq (org-rolodex-by-id "id-2") c2))
    (should-not (org-rolodex-by-id "missing"))
    ;; Contact completion disambiguates 3 colliding names and sets metadata.
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt table &rest _args)
                 (setq captured-table table)
                 (nth 2 (all-completions "" table)))))
      (let ((picked (org-rolodex-read-contact)))
        (should (eq picked c3))
        (let* ((meta (completion-metadata "" captured-table nil))
               (affix (completion-metadata-get meta 'affixation-function))
               (cands (all-completions "" captured-table))
               (affixed (funcall affix cands)))
          (should (eq (completion-metadata-get meta 'category)
                      'org-rolodex-contact))
          (should (= (length cands) 3))
          (should (string-suffix-p "(beta) #2" (nth 2 cands)))
          (should (eq (get-text-property 0 'face (nth 2 (car affixed)))
                      'completions-annotations)))))
    ;; Uniform 3-key plist for email, phone, and address readers + copy commands.
    (let ((kill-ring nil))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_prompt table &rest _args)
                   (setq captured-table table)
                   (car (all-completions "" table)))))
        (let ((res (org-rolodex-read-email)))
          (should (eq (plist-get res :contact) c1))
          (should (equal (plist-get res :label) "Work"))
          (should (equal (plist-get res :value) "jane@work.example"))
          (should (eq (completion-metadata-get
                       (completion-metadata "" captured-table nil)
                       'category)
                      'org-rolodex-email)))
        (should (equal (org-rolodex-copy-phone) "+1-555-0100"))
        (should (equal (car kill-ring) "+1-555-0100"))
        (should (equal (org-rolodex-copy-address)
                       "123 Main St, Springfield, IL 62701"))))))

;;; Pure validation (all 17 canonical diagnostic codes)

(ert-deftest org-rolodex-test-validate-all-17-codes ()
  "Pure validator emits all 17 canonical codes with zero I/O and nil lines."
  (let* ((c-errors
          (org-rolodex-parse-entry
           :file "/tmp/a.org"
           :pos 1
           :level 0
           :name nil
           :tags '("contact")
           :properties
           '(("ID" . "dup-id")
             ("EMAIL" . "")
             ("EMAIL_WORK" . "alice@work.example\u200b")
             ("EMAIL_BAD" . "Alice <alice@example.org>")
             ("EMAIL_DOT" . ".alice@example.org")
             ("EMAIL_NOTLD" . "alice@localhost")
             ("EMAIL_DUP1" . "shared@example.org")
             ("EMAIL_DUP2" . "SHARED@example.org")
             ("EMAIL_DUP2" . "second@example.org")
             ("EMAIL_PLUS+" . "plus@example.org")
             ("PHONE_BAD" . "+1-555-0100 ext abc")
             ("PHONE_SHORT" . "12")
             ("PHONE_DUP1" . "+1-555-0100")
             ("PHONE_DUP2" . "+1 (555) 0100")
             ("PHONE_EXT1" . "+1-555-0101 ext 101")
             ("PHONE_EXT2" . "+1-555-0101 ext 202")
             ("PHONE_DE" . "+49-555-0100")
             ("URL_BAD" . "example.org")
             ("URL_NOHOST" . "https://")
             ("ROAM_ALIASES" . "\"Unclosed")
             ("BIRTHDAY" . "1900-02-29"))))
         (c-warnings
          (org-rolodex-parse-entry
           :file "/tmp/b.org"
           :pos 1
           :level 0
           :name "Bob"
           :tags '("contact")
           :properties
           '(("ID" . "dup-id")
             ("EMAIL" . "shared@example.org")
             ("PHONE" . "+1-555-0100")
             ("BIRTHDAY" . "<2099-05-12 Tue>"))))
         (c-yearless
          (org-rolodex-parse-entry
           :file "/tmp/c.org"
           :pos 1
           :level 0
           :name "Cara"
           :tags '("contact")
           :properties
           '(("ID" . "")
             ("BIRTHDAY" . "--12-31"))))
         (c-yearless-2
          (org-rolodex-parse-entry
           :file "/tmp/d.org"
           :pos 1
           :level 0
           :name "Dan"
           :tags '("contact")
           :properties
           '(("ID" . "")
             ("URL_OK" . "https://dan.example/about")
             ("PHONE_INTL" . "+49-555-0101"))))
         (diags (org-rolodex-validate-all
                 (list c-errors c-warnings c-yearless c-yearless-2)
                 "2026-06-01"))
         (codes (delete-dups (mapcar #'org-rolodex-diagnostic-code diags))))
    ;; Every single one of the 17 canonical codes must appear.
    (dolist (expected
             '(property-empty
               property-invisible-char
               email-invalid-syntax
               phone-invalid-syntax
               birthday-invalid-date
               url-invalid-syntax
               alias-unbalanced-quotes
               id-duplicate
               name-missing
               property-duplicate-key
               property-plus-continuation
               birthday-active-timestamp
               birthday-future-date
               email-duplicate
               email-duplicate-across-contacts
               phone-duplicate
               phone-duplicate-across-contacts))
      (should (memq expected codes)))
    ;; Pure validation never populates `line', and `field' is strictly string or nil.
    (dolist (d diags)
      (should-not (org-rolodex-diagnostic-line d))
      (should (or (null (org-rolodex-diagnostic-field d))
                  (stringp (org-rolodex-diagnostic-field d)))))
    ;; Invisible char diagnostic reports exact U+200B.
    (let ((inv (cl-find 'property-invisible-char diags
                        :key #'org-rolodex-diagnostic-code)))
      (should (string-search "U+200B" (org-rolodex-diagnostic-message inv))))
    ;; Yearless --12-31 never triggers birthday-future-date, and blank IDs never collide.
    (should-not (cl-find-if (lambda (d)
                              (and (equal (org-rolodex-diagnostic-file d)
                                          "/tmp/c.org")
                                   (memq (org-rolodex-diagnostic-code d)
                                         '(birthday-future-date id-duplicate))))
                            diags))
    ;; Distinct extensions and distinct country codes do not collide.
    (should-not (cl-find-if
                 (lambda (d)
                   (and (eq (org-rolodex-diagnostic-code d) 'phone-duplicate)
                        (member (org-rolodex-diagnostic-field d)
                                '("PHONE_EXT2" "PHONE_DE"))))
                 diags))
    ;; `org-rolodex-ignored-diagnostics' suppresses listed codes.
    (let* ((org-rolodex-ignored-diagnostics '(name-missing id-duplicate))
           (filtered (org-rolodex-validate-all (list c-errors c-warnings)
                                               "2026-06-01")))
      (should-not (cl-find 'name-missing filtered
                           :key #'org-rolodex-diagnostic-code))
      (should-not (cl-find 'id-duplicate filtered
                           :key #'org-rolodex-diagnostic-code)))))

(ert-deftest org-rolodex-test-validate-scopes-drawer-warnings-to-contact-props ()
  "Duplicate-key and `+' continuation warnings apply only to contact properties."
  (let ((clean
         (org-rolodex-parse-entry
          :file "/tmp/non-contact.org"
          :pos 1
          :level 0
          :name "Clean Contact"
          :tags '("contact")
          :properties
          '(("ID" . "00000000-0000-4000-8000-000000000050")
            ("CREATED" . "[2026-01-01 Thu 09:00]")
            ("CREATED" . "[2026-01-01 Thu 09:00]")
            ("PARENTS" . "[[id:00000000-0000-4000-8000-000000000051][Parent A]]")
            ("PARENTS+" . "[[id:00000000-0000-4000-8000-000000000052][Parent B]]")
            ("NOTES" . "")
            ("EMAIL" . "clean@example.org"))))
        (flagged
         (org-rolodex-parse-entry
          :file "/tmp/contact-warnings.org"
          :pos 1
          :level 0
          :name "Flagged Contact"
          :tags '("contact")
          :properties
          '(("ID" . "00000000-0000-4000-8000-000000000053")
            ("EMAIL+" . "extra@example.org")
            ("EMAIL_WORK" . "first@work.example")
            ("EMAIL_WORK" . "second@work.example")))))
    (should-not (org-rolodex-validate-contact clean "2026-06-01"))
    (let ((diags (org-rolodex-validate-contact flagged "2026-06-01")))
      (should (equal (mapcar (lambda (d)
                               (list (org-rolodex-diagnostic-severity d)
                                     (org-rolodex-diagnostic-code d)
                                     (org-rolodex-diagnostic-field d)))
                             diags)
                     '((warning property-duplicate-key "EMAIL_WORK")
                       (warning property-plus-continuation "EMAIL+")))))
    ;; Disabling `org-rolodex-aliases-property' excludes ROAM_ALIASES from scope.
    (let ((alias-contact
           (org-rolodex-parse-entry
            :file "/tmp/alias-scope.org"
            :pos 1
            :level 0
            :name "Alias Scope"
            :tags '("contact")
            :properties
            '(("ROAM_ALIASES" . "\"Al\"")
              ("ROAM_ALIASES+" . "\"Ally\"")))))
      (should (memq 'property-plus-continuation
                    (mapcar #'org-rolodex-diagnostic-code
                            (org-rolodex-validate-contact alias-contact
                                                          "2026-06-01"))))
      (let ((org-rolodex-aliases-property nil))
        (should-not (org-rolodex-validate-contact alias-contact
                                                  "2026-06-01"))))))

;;; Line resolution, check-mode, and batch CI

(ert-deftest org-rolodex-test-resolve-lines-check-mode-and-batch ()
  "Line resolution, `org-rolodex-check-mode', revert, and batch exit work cleanly."
  (let* ((tmp (make-temp-file "org-rolodex dir:test-" t))
         (file (expand-file-name "my:contact file.org" tmp)))
    (unwind-protect
        (progn
          (with-temp-file file
            (insert
             ":PROPERTIES:\n"
             ":ID: 00000000-0000-4000-8000-000000000010\n"
             ":EMAIL: good@example.org\n"
             ":EMAIL_BAD: bad-email\n"
             ":BIRTHDAY: <1990-05-12 Sat>\n"
             ":END:\n"
             "#+title: Space File\n"
             "#+filetags: :contact:\n"))
          (let* ((tn (file-truename file))
                 (contacts (org-rolodex-source-files (list tn)))
                 (raw-diags (org-rolodex-validate-all contacts "2026-06-01"))
                 (resolved (org-rolodex--resolve-diagnostic-lines raw-diags))
                 (err-diag (cl-find 'email-invalid-syntax resolved
                                    :key #'org-rolodex-diagnostic-code))
                 (warn-diag (cl-find 'birthday-active-timestamp resolved
                                     :key #'org-rolodex-diagnostic-code)))
            (should (= (org-rolodex-diagnostic-line err-diag) 4))
            (should (= (org-rolodex-diagnostic-line warn-diag) 5))
            ;; Verify compilation regexp parses spaces & colons + severity groups.
            (let ((err-line (org-rolodex--format-diagnostic err-diag))
                  (warn-line (org-rolodex--format-diagnostic warn-diag)))
              (should (string-match org-rolodex-check--error-regexp err-line))
              (should (equal (match-string 1 err-line) tn))
              (should (equal (match-string 2 err-line) "4"))
              (should (match-string 3 err-line))
              (should-not (match-string 4 err-line))
              (should (string-match org-rolodex-check--error-regexp warn-line))
              (should (equal (match-string 2 warn-line) "5"))
              (should (match-string 4 warn-line)))
            ;; Check `org-rolodex-check-buffer' sets `next-error-last-buffer',
            ;; remaps `recompile' -> `revert-buffer', and re-checks the buffer.
            (let ((src-buf (find-file-noselect tn))
                  (check-buf nil))
              (unwind-protect
                  (progn
                    (cl-letf (((symbol-function 'pop-to-buffer) #'identity))
                      (org-rolodex-check-buffer src-buf))
                    (setq check-buf (get-buffer "*org-rolodex-check*"))
                    (should (eq next-error-last-buffer check-buf))
                    (with-current-buffer check-buf
                      (should (derived-mode-p 'org-rolodex-check-mode))
                      (should (eq (command-remapping 'recompile)
                                  #'revert-buffer))
                      (should (string-search "bad-email" (buffer-string))))
                    ;; Fix the open buffer (without saving!) and revert check buffer.
                    (with-current-buffer src-buf
                      (goto-char (point-min))
                      (search-forward "bad-email")
                      (replace-match "fixed@example.org"))
                    (cl-letf (((symbol-function 'pop-to-buffer) #'identity))
                      (with-current-buffer check-buf
                        (revert-buffer t t)))
                    (with-current-buffer check-buf
                      (should-not (string-search "email-invalid-syntax"
                                                 (buffer-string)))))
                (when (buffer-live-p src-buf)
                  (with-current-buffer src-buf (set-buffer-modified-p nil))
                  (kill-buffer src-buf))
                (when (buffer-live-p check-buf)
                  (kill-buffer check-buf))))
            ;; Batch API returns integer error count; wrapper calls `kill-emacs'.
            (let ((output nil)
                  (exit-code nil))
              (setq output
                    (with-output-to-string
                      (should (= (org-rolodex-check-batch contacts "2026-06-01")
                                 1))))
              (should (string-search "[email-invalid-syntax]" output))
              (let ((org-rolodex-source-function (lambda () contacts)))
                (cl-letf (((symbol-function 'kill-emacs)
                           (lambda (&optional code) (setq exit-code code))))
                  (with-output-to-string
                    (org-rolodex-check-batch-and-exit)))
                (should (= exit-code 1))))))
      (delete-directory tmp t))))

;;; Visit, drift recovery, and Org fold reveal (loads `org'; load-time features captured above)

(ert-deftest org-rolodex-test-visit-drift-and-fold-reveal ()
  "Visiting recovers from drifted `:ID:' positions and reveals folded headings."
  (should-error (org-rolodex-visit (org-rolodex-contact-create :name "No File"))
                :type 'user-error)
  (let* ((tmp (make-temp-file "org-rolodex-visit-" t))
         (file (expand-file-name "outline.org" tmp))
         (buf nil))
    (unwind-protect
        (progn
          (with-temp-file file
            (insert
             "* Section\n"
             "** Deep Contact :contact:\n"
             ":PROPERTIES:\n"
             ":ID: 00000000-0000-4000-8000-000000000099\n"
             ":EMAIL: deep@example.org\n"
             ":END:\n"
             "Body text.\n"))
          (setq buf (find-file-noselect file))
          (with-current-buffer buf
            (org-mode)
            ;; Insert leading lines so stored `:pos 11' has drifted, then fold.
            (goto-char (point-min))
            (insert "# Extra header line 1\n# Extra header line 2\n")
            (org-overview)
            (narrow-to-region (point-min) (+ (point-min) 15)))
          (let ((contact (org-rolodex-contact-create
                          :id "00000000-0000-4000-8000-000000000099"
                          :file (file-truename file)
                          :pos 11
                          :level 2
                          :name "Deep Contact")))
            (cl-letf (((symbol-function 'pop-to-buffer-same-window)
                       (lambda (b) (set-buffer b))))
              (org-rolodex-visit contact))
            (with-current-buffer buf
              (should (looking-at-p "^\\*\\* Deep Contact :contact:"))
              (should-not (invisible-p (point))))))
      (when (buffer-live-p buf)
        (with-current-buffer buf (set-buffer-modified-p nil))
        (kill-buffer buf))
      (delete-directory tmp t))))

(provide 'org-rolodex-test)

;;; org-rolodex-test.el ends here
