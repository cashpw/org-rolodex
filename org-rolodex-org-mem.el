;;; org-rolodex-org-mem.el --- Optional org-mem source for org-rolodex -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cash Prokop-Weaver

;; Author: Cash Prokop-Weaver <cashbweaver@gmail.com>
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

;; Optional `org-mem' source adapter for `org-rolodex'.
;;
;; Avoids a top-level `(require 'org-mem)' so core builds and tests keep
;; zero third-party dependencies.  Waits for active `org-mem' scans via
;; `org-mem-await', replaces cached entries for in-scope open Org buffers
;; with live buffer scans, and converts remaining `org-mem' entries
;; through `org-rolodex-parse-entry'.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'org-rolodex)

(declare-function org-mem-await "org-mem" (message n-secs))
(declare-function org-mem-all-entries "org-mem" ())
(declare-function org-mem-file-known-p "org-mem" (file))
(declare-function org-mem-entry-file-truename "org-mem" (x))
(declare-function org-mem-entry-pos "org-mem" (x))
(declare-function org-mem-entry-level "org-mem" (x))
(declare-function org-mem-entry-title-maybe "org-mem" (x))
(declare-function org-mem-entry-tags-local "org-mem" (x))
(declare-function org-mem-entry-properties-local "org-mem" (x))
(declare-function org-mem-entry-keywords "org-mem" (x))

(defcustom org-rolodex-org-mem-await-seconds 10
  "Maximum seconds to wait for an active `org-mem' scan before failing."
  :type 'number
  :group 'org-rolodex)

;;;###autoload
(defun org-rolodex-source-org-mem ()
  "Return contacts from `org-mem' overlaid with live in-scope Org buffers.
Intended as a value for `org-rolodex-source-function'.  Uses
`org-mem-all-entries' (not `org-mem-all-id-nodes') so contacts without
an `:ID:' property are included, and matches only local tags.  Signals
`org-rolodex-source-error' if `org-mem' is unavailable or
`org-mem-await' times out."
  (unless (or (fboundp 'org-mem-all-entries)
              (require 'org-mem nil t))
    (signal 'org-rolodex-source-error
            (list "Optional dependency `org-mem' is not available"
                  :reason :missing-dependency)))
  (unless (org-mem-await "org-rolodex waiting for org-mem..."
                         org-rolodex-org-mem-await-seconds)
    (signal 'org-rolodex-source-error
            (list "Timed out waiting for `org-mem' scan to finish"
                  :reason :org-mem-unready)))
  (let* ((watch-dirs
          (cl-loop for dir in (bound-and-true-p org-mem-watch-dirs)
                   when (and (stringp dir) (file-directory-p dir))
                   collect (file-name-as-directory
                            (file-truename (expand-file-name dir)))))
         (scope-pred
          (lambda (tn)
            (or (and (fboundp 'org-mem-file-known-p)
                     (org-mem-file-known-p tn))
                (cl-some (lambda (dir) (string-prefix-p dir tn))
                         watch-dirs))))
         (open-result (org-rolodex-scan-open-buffers scope-pred))
         (open-seen (cdr open-result))
         (mem-contacts nil))
    (dolist (entry (org-mem-all-entries))
      (let ((tn (org-mem-entry-file-truename entry)))
        (when (and (stringp tn)
                   (not (string-empty-p tn))
                   (not (org-rolodex--excluded-path-p tn))
                   (not (gethash tn open-seen)))
          (let* ((level (or (org-mem-entry-level entry) 0))
                 ;; For level-0, parse all FILETAGS keywords because
                 ;; `org-mem-entry-tags-local' drops second lines and
                 ;; space-separated tags.
                 (tags (if (zerop level)
                           (org-rolodex--parse-filetags
                            (or (cdr (assoc "FILETAGS"
                                            (org-mem-entry-keywords entry)))
                                (org-mem-entry-tags-local entry)))
                         (cl-loop for tag in (org-mem-entry-tags-local entry)
                                  for clean = (and (stringp tag)
                                                   (org-rolodex--ascii-trim
                                                    (substring-no-properties tag)))
                                  when (and clean (not (string-empty-p clean)))
                                  collect clean))))
            (when (or (null org-rolodex-tag)
                      (member org-rolodex-tag tags))
              (let* ((title (org-mem-entry-title-maybe entry))
                     (raw-title (when (stringp title)
                                  (let ((s (org-rolodex--ascii-trim title)))
                                    (unless (string-empty-p s) s))))
                     ;; `org-mem' stores properties in reverse drawer order
                     ;; and converts literal `:KEY: nil' values into nil.
                     (props (cl-loop
                             for (k . v)
                             in (reverse (org-mem-entry-properties-local entry))
                             collect (cons k (if (null v) "nil" v))))
                     (pos (org-mem-entry-pos entry)))
                (when (or org-rolodex-tag (> level 0) raw-title tags props)
                  (push (org-rolodex-parse-entry
                         :file tn
                         :pos (and (integerp pos) (>= pos 1) pos)
                         :level level
                         :name raw-title
                         :tags tags
                         :properties props)
                        mem-contacts))))))))
    (append (car open-result) (nreverse mem-contacts))))

(provide 'org-rolodex-org-mem)

;;; org-rolodex-org-mem.el ends here
