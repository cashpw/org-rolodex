;;; org-rolodex-org-mem-test.el --- Tests for org-rolodex-org-mem -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cash Prokop-Weaver
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Isolated ERT suite for `org-rolodex-org-mem' using mocked `org-mem'
;; entry accessors so tests run with zero external dependencies.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'org-rolodex-org-mem)

(cl-defstruct (org-rolodex-org-mem-test--entry
               (:constructor org-rolodex-org-mem-test--make-entry))
  file-truename pos level title-maybe tags-local properties-local keywords)

(ert-deftest org-rolodex-org-mem-test-missing-dependency ()
  "Missing `org-mem' signals `org-rolodex-source-error' with `:missing-dependency'."
  (cl-letf (((symbol-function 'require)
             (lambda (feat &optional _filename noerror)
               (if (eq feat 'org-mem)
                   (unless noerror (error "Missing"))
                 t))))
    (let ((err (should-error (org-rolodex-source-org-mem)
                             :type 'org-rolodex-source-error)))
      (should (eq (plist-get (cddr err) :reason) :missing-dependency)))))

(ert-deftest org-rolodex-org-mem-test-await-timeout ()
  "Timeout in `org-mem-await' signals `org-rolodex-source-error'."
  (cl-letf (((symbol-function 'org-mem-all-entries) (lambda () nil))
            ((symbol-function 'org-mem-await) (lambda (_msg _secs) nil)))
    (let ((err (should-error (org-rolodex-source-org-mem)
                             :type 'org-rolodex-source-error)))
      (should (eq (plist-get (cddr err) :reason) :org-mem-unready)))))

(ert-deftest org-rolodex-org-mem-test-entry-conversion-and-edge-cases ()
  "Adapter handles multi-line/space filetags, nil property values, order, and titles."
  (let* ((e-level0
          (org-rolodex-org-mem-test--make-entry
           :file-truename "/tmp/notes/jane.org"
           :pos 1
           :level 0
           :title-maybe "Jane Doe"
           ;; Emulate org-mem dropping 2nd #+filetags: line from tags-local.
           :tags-local '("person")
           :keywords '(("FILETAGS" ":person:" "contact family"))
           ;; Emulate org-mem storing properties in reverse drawer order and
           ;; mapping literal `:KEY: nil' to symbol `nil'.
           :properties-local '(("EMAIL_WORK" . "jane@work.example")
                               ("CUSTOM_NIL" . nil)
                               ("EMAIL" . "jane@personal.example")
                               ("ID" . "00000000-0000-4000-8000-000000000001"))))
         (e-heading-untitled
          (org-rolodex-org-mem-test--make-entry
           :file-truename "/tmp/notes/headings.org"
           :pos 42
           :level 1
           :title-maybe "   "
           :tags-local '("contact" "  ")
           :properties-local '(("EMAIL" . "untitled@example.org"))))
         (e-heading-no-local-tag
          (org-rolodex-org-mem-test--make-entry
           :file-truename "/tmp/notes/headings.org"
           :pos 99
           :level 2
           :title-maybe "Inherited Only"
           :tags-local nil
           :properties-local '(("EMAIL" . "skip@example.org"))))
         (e-excluded
          (org-rolodex-org-mem-test--make-entry
           :file-truename "/tmp/notes/jane.sync-conflict-123.org"
           :pos 1
           :level 0
           :title-maybe "Conflict Copy"
           :tags-local '("contact")
           :keywords '(("FILETAGS" ":contact:")))))
    (cl-letf (((symbol-function 'org-mem-await) (lambda (_m _s) t))
              ((symbol-function 'org-mem-file-known-p) (lambda (_f) nil))
              ((symbol-function 'org-mem-all-entries)
               (lambda ()
                 (list e-level0 e-heading-untitled e-heading-no-local-tag
                       e-excluded)))
              ((symbol-function 'org-mem-entry-file-truename)
               #'org-rolodex-org-mem-test--entry-file-truename)
              ((symbol-function 'org-mem-entry-pos)
               #'org-rolodex-org-mem-test--entry-pos)
              ((symbol-function 'org-mem-entry-level)
               #'org-rolodex-org-mem-test--entry-level)
              ((symbol-function 'org-mem-entry-title-maybe)
               #'org-rolodex-org-mem-test--entry-title-maybe)
              ((symbol-function 'org-mem-entry-tags-local)
               #'org-rolodex-org-mem-test--entry-tags-local)
              ((symbol-function 'org-mem-entry-properties-local)
               #'org-rolodex-org-mem-test--entry-properties-local)
              ((symbol-function 'org-mem-entry-keywords)
               #'org-rolodex-org-mem-test--entry-keywords))
      (let ((contacts (org-rolodex-source-org-mem)))
        (should (= (length contacts) 2))
        (let ((c0 (nth 0 contacts))
              (c1 (nth 1 contacts)))
          (should (equal (org-rolodex-contact-name c0) "Jane Doe"))
          (should (equal (org-rolodex-contact-tags c0)
                         '("person" "contact" "family")))
          ;; Reversed properties-local restored to drawer order.
          (should (equal (org-rolodex-contact-emails c0)
                         '((nil . "jane@personal.example")
                           ("Work" . "jane@work.example"))))
          ;; `:CUSTOM_NIL: nil' restored to literal string "nil".
          (should (equal (org-rolodex-contact-property c0 "CUSTOM_NIL") "nil"))
          ;; Blank title-maybe coerced to nil.
          (should-not (org-rolodex-contact-name c1))
          (should (equal (org-rolodex-contact-tags c1) '("contact"))))))))

(ert-deftest org-rolodex-org-mem-test-scoped-open-buffer-override ()
  "In-scope open buffers override cached `org-mem' entries; out-of-scope buffers are ignored."
  (let* ((tmp (make-temp-file "org-rolodex-mem-" t))
         (known-file (expand-file-name "known.org" tmp))
         (outside-file (expand-file-name "outside.org" tmp))
         (known-buf nil)
         (outside-buf nil))
    (unwind-protect
        (progn
          (with-temp-file known-file
            (insert "#+title: Cached Name\n#+filetags: :contact:\n"))
          (with-temp-file outside-file
            (insert "#+title: Outside Contact\n#+filetags: :contact:\n"))
          (let* ((known-tn (file-truename known-file))
                 (cached-entry
                  (org-rolodex-org-mem-test--make-entry
                   :file-truename known-tn
                   :pos 1
                   :level 0
                   :title-maybe "Cached Name"
                   :tags-local '("contact")
                   :keywords '(("FILETAGS" ":contact:")))))
            (setq known-buf (find-file-noselect known-file)
                  outside-buf (find-file-noselect outside-file))
            (with-current-buffer known-buf
              (erase-buffer)
              (insert "#+title: Live Edited Name\n#+filetags: :contact:\n"))
            (cl-letf (((symbol-function 'derived-mode-p)
                       (lambda (&rest modes) (memq 'org-mode modes)))
                      ((symbol-function 'org-mem-await) (lambda (_m _s) t))
                      ((symbol-function 'org-mem-file-known-p)
                       (lambda (f) (when (equal f known-tn) known-tn)))
                      ((symbol-function 'org-mem-all-entries)
                       (lambda () (list cached-entry)))
                      ((symbol-function 'org-mem-entry-file-truename)
                       #'org-rolodex-org-mem-test--entry-file-truename)
                      ((symbol-function 'org-mem-entry-pos)
                       #'org-rolodex-org-mem-test--entry-pos)
                      ((symbol-function 'org-mem-entry-level)
                       #'org-rolodex-org-mem-test--entry-level)
                      ((symbol-function 'org-mem-entry-title-maybe)
                       #'org-rolodex-org-mem-test--entry-title-maybe)
                      ((symbol-function 'org-mem-entry-tags-local)
                       #'org-rolodex-org-mem-test--entry-tags-local)
                      ((symbol-function 'org-mem-entry-properties-local)
                       #'org-rolodex-org-mem-test--entry-properties-local)
                      ((symbol-function 'org-mem-entry-keywords)
                       #'org-rolodex-org-mem-test--entry-keywords))
              (let ((contacts (org-rolodex-source-org-mem)))
                (should (= (length contacts) 1))
                (should (equal (org-rolodex-contact-name (car contacts))
                               "Live Edited Name"))))))
      (dolist (b (list known-buf outside-buf))
        (when (buffer-live-p b)
          (with-current-buffer b (set-buffer-modified-p nil))
          (kill-buffer b)))
      (delete-directory tmp t))))

(provide 'org-rolodex-org-mem-test)

;;; org-rolodex-org-mem-test.el ends here
