;;; org-rolodex-message.el --- Message-mode integration for org-rolodex -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cash Prokop-Weaver

;; Author: Cash Prokop-Weaver <cashbweaver@gmail.com>
;; Keywords: outlines, comm, mail, convenience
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

;; Optional `message-mode' integration for `org-rolodex'.
;;
;; Works across `message-mode' and all derived compose modes
;; (`notmuch-message-mode', `mu4e-compose-mode', Gnus, `org-msg', and
;; `compose-mail').  Installs zero hooks or keybindings on load.
;;
;; Provides RFC 5322 recipient formatting, `To'/`Cc'/`Bcc' header set
;; and append commands that never pollute `kill-ring' or leak forwarded
;; body headers, and an opt-in `completion-at-point' function
;; `org-rolodex-message-completion-at-point'.

;;; Code:

(require 'cl-lib)
(require 'message)
(require 'subr-x)
(require 'org-rolodex)

(defconst org-rolodex-message--specials-regexp
  (rx (char "()<>@,;:\\\".[]"))
  "Regexp matching RFC 5322 specials requiring quoted display names.")

(defconst org-rolodex-message--completion-headers
  '("To" "Cc" "Bcc" "Reply-To" "Resent-To" "Resent-Cc" "Resent-Bcc")
  "RFC 5322 recipient header names eligible for header completion.")

(defun org-rolodex-message-format-recipient (name email)
  "Format NAME and EMAIL as an RFC 5322 recipient string.
Strips CR and LF characters to prevent header injection, returns bare
EMAIL when NAME is nil or blank, and quotes NAME when it contains RFC
5322 specials."
  (let* ((clean-email (string-trim (replace-regexp-in-string "[\r\n]+" "" email)))
         (clean-name (when (stringp name)
                       (org-rolodex--ascii-trim
                        (replace-regexp-in-string "[\r\n]+" " " name)))))
    (cond
     ((or (null clean-name) (string-empty-p clean-name))
      clean-email)
     ((string-match-p org-rolodex-message--specials-regexp clean-name)
      (format "\"%s\" <%s>"
              (replace-regexp-in-string "[\\\\\"]" "\\\\\\&" clean-name)
              clean-email))
     (t
      (format "%s <%s>" clean-name clean-email)))))

(defun org-rolodex-message--ensure-message-buffer ()
  "Signal a `user-error' unless the current buffer derives from `message-mode'."
  (unless (derived-mode-p 'message-mode)
    (user-error "Not in a message buffer")))

(defun org-rolodex-message--header-separator-pos ()
  "Return the start position of `mail-header-separator' in the current buffer."
  (save-excursion
    (goto-char (point-min))
    (let ((case-fold-search nil))
      (when (re-search-forward
             (concat "^" (regexp-quote mail-header-separator) "$")
             nil t)
        (match-beginning 0)))))

(defun org-rolodex-message-set-header (header recipient)
  "Set message HEADER to RECIPIENT in the current compose buffer.
Preserves existing header order, widens around header edits, and guards
`mail-header-separator' so narrowed buffers and malformed drafts never
corrupt text."
  (org-rolodex-message--ensure-message-buffer)
  (save-excursion
    (save-restriction
      (widen)
      (unless (org-rolodex-message--header-separator-pos)
        (user-error "Message header separator not found"))
      (let ((found nil))
        (save-restriction
          (message-narrow-to-headers-or-head)
          (goto-char (point-min))
          (let ((case-fold-search t)
                (re (concat "^" (regexp-quote header) ":")))
            ;; Replace the first occurrence in place and strip mixed-case duplicates.
            (while (re-search-forward re nil t)
              (let ((start (match-beginning 0)))
                (forward-line 1)
                (while (and (not (eobp)) (looking-at-p "[ \t]"))
                  (forward-line 1))
                (delete-region start (point))
                (unless found
                  (setq found t)
                  (insert header ": " recipient "\n"))))))
        (unless found
          (message-replace-header
           header recipient
           (pcase (downcase header)
             ("to" '("From"))
             ("cc" '("To" "From"))
             ("bcc" '("Cc" "To" "From"))
             (_ '("Bcc" "Cc" "To" "From")))))))))

(defun org-rolodex-message-append-header (header recipient)
  "Append RECIPIENT to message HEADER in the current compose buffer."
  (org-rolodex-message--ensure-message-buffer)
  (let* ((existing
          (save-excursion
            (save-restriction
              (widen)
              (unless (org-rolodex-message--header-separator-pos)
                (user-error "Message header separator not found"))
              (message-narrow-to-headers-or-head)
              (message-fetch-field header))))
         (clean (and (stringp existing)
                     (string-trim existing "[ \t\n]+" "[ \t\n,]+"))))
    (org-rolodex-message-set-header
     header (if (and clean (not (string-empty-p clean)))
                (concat clean ", " recipient)
              recipient))))

(defun org-rolodex-message--read-recipient (prompt)
  "Ensure a `message-mode' buffer, prompt with PROMPT, and format a recipient."
  (org-rolodex-message--ensure-message-buffer)
  (let* ((picked (org-rolodex-read-email prompt))
         (contact (plist-get picked :contact))
         (email (plist-get picked :value)))
    (org-rolodex-message-format-recipient
     (org-rolodex-contact-name contact) email)))

;;;###autoload
(defun org-rolodex-message-set-to ()
  "Prompt for a contact email and set the `To' header."
  (interactive nil message-mode)
  (org-rolodex-message-set-header
   "To" (org-rolodex-message--read-recipient "Set To: ")))

;;;###autoload
(defun org-rolodex-message-append-to ()
  "Prompt for a contact email and append it to the `To' header."
  (interactive nil message-mode)
  (org-rolodex-message-append-header
   "To" (org-rolodex-message--read-recipient "Append To: ")))

;;;###autoload
(defun org-rolodex-message-set-cc ()
  "Prompt for a contact email and set the `Cc' header."
  (interactive nil message-mode)
  (org-rolodex-message-set-header
   "Cc" (org-rolodex-message--read-recipient "Set Cc: ")))

;;;###autoload
(defun org-rolodex-message-append-cc ()
  "Prompt for a contact email and append it to the `Cc' header."
  (interactive nil message-mode)
  (org-rolodex-message-append-header
   "Cc" (org-rolodex-message--read-recipient "Append Cc: ")))

;;;###autoload
(defun org-rolodex-message-set-bcc ()
  "Prompt for a contact email and set the `Bcc' header."
  (interactive nil message-mode)
  (org-rolodex-message-set-header
   "Bcc" (org-rolodex-message--read-recipient "Set Bcc: ")))

;;;###autoload
(defun org-rolodex-message-append-bcc ()
  "Prompt for a contact email and append it to the `Bcc' header."
  (interactive nil message-mode)
  (org-rolodex-message-append-header
   "Bcc" (org-rolodex-message--read-recipient "Append Bcc: ")))

;;; Opt-in header completion-at-point

(defun org-rolodex-message--completion-bounds ()
  "Return `(START . END)' for recipient completion at point, or nil.
Handles folded multiline headers and commas or colons inside RFC 5322
quoted display names."
  (when (derived-mode-p 'message-mode)
    (let ((pt (point))
          (sep-pos (save-excursion
                     (save-restriction
                       (widen)
                       (org-rolodex-message--header-separator-pos)))))
      (when (and sep-pos (< pt sep-pos))
        (save-excursion
          (beginning-of-line)
          (while (and (not (bobp)) (looking-at-p "[ \t]"))
            (forward-line -1))
          (when (looking-at "^\\([^:\n]+\\):")
            (let ((header (match-string-no-properties 1))
                  (colon-end (match-end 0)))
              (when (and (>= pt colon-end)
                         (cl-member header
                                    org-rolodex-message--completion-headers
                                    :test #'string-equal-ignore-case))
                ;; Scan forward from after HEADER: tracking RFC 5322 quotes.
                (let ((pos colon-end)
                      (last-sep colon-end)
                      (in-quote nil)
                      (escaped nil))
                  (while (< pos pt)
                    (let ((ch (char-after pos)))
                      (cond
                       (escaped
                        (setq escaped nil))
                       ((and in-quote (= ch ?\\))
                        (setq escaped t))
                       ((= ch ?\")
                        (setq in-quote (not in-quote)))
                       ((and (not in-quote) (= ch ?,))
                        (setq last-sep (1+ pos)))))
                    (setq pos (1+ pos)))
                  (goto-char last-sep)
                  (skip-chars-forward " \t\n" pt)
                  (cons (point) pt))))))))))

(defun org-rolodex-message--build-completion-data ()
  "Build `(CANDIDATES ALIAS-MAP ANN-TABLE)' from `org-rolodex-all'."
  (let ((candidates nil)
        (seen (make-hash-table :test #'equal))
        (alias-map (make-hash-table :test #'equal))
        (ann-table (make-hash-table :test #'equal)))
    (dolist (contact (org-rolodex-all))
      (let ((name (org-rolodex-contact-name contact))
            (aliases (org-rolodex-contact-aliases contact)))
        (dolist (entry (org-rolodex-contact-emails contact))
          (let* ((label (car entry))
                 (email (cdr entry))
                 (primary (org-rolodex-message-format-recipient name email)))
            (unless (gethash primary seen)
              (puthash primary t seen)
              (puthash primary (or label "") ann-table)
              (push primary candidates))
            (dolist (alias aliases)
              (let ((alias-cand (org-rolodex-message-format-recipient
                                 alias email)))
                (unless (or (string= alias-cand primary)
                            (gethash alias-cand seen))
                  (puthash alias-cand t seen)
                  (puthash alias-cand primary alias-map)
                  (puthash alias-cand
                           (cond
                            ((and name label) (format "%s (%s)" name label))
                            (name name)
                            (label label)
                            (t ""))
                           ann-table)
                  (push alias-cand candidates))))))))
    (list (nreverse candidates) alias-map ann-table)))

;;;###autoload
(defun org-rolodex-message-completion-at-point ()
  "Complete `org-rolodex' recipients in `message-mode' address headers.
Returns nil immediately outside recipient headers without touching disk.
Uses `:exclusive \\='no' with a case-insensitive custom completion table
so unmatched input falls through to subsequent backends such as
`message-completion-function' or `notmuch-address-expand-name', and
rewrites matched alias candidates to canonical `Name <email>' form."
  (when-let* ((bounds (org-rolodex-message--completion-bounds)))
    (let ((loaded nil)
          (candidates nil)
          (alias-map nil)
          (ann-table nil))
      (cl-labels
          ((ensure-data ()
             (unless loaded
               (setq loaded t)
               (pcase-let ((`(,cands ,amap ,atab)
                            (org-rolodex-message--build-completion-data)))
                 (setq candidates cands
                       alias-map amap
                       ann-table atab))))
           (substring-matches (str pred)
             (let ((needle (downcase str))
                   (seen-canon (make-hash-table :test #'equal))
                   (matches nil))
               ;; Deduplicate by canonical recipient so an alias candidate does
               ;; not duplicate a primary candidate already matched by email.
               (dolist (cand candidates)
                 (when (and (string-search needle (downcase cand))
                            (or (null pred) (funcall pred cand)))
                   (let ((canon (gethash cand alias-map cand)))
                     (unless (gethash canon seen-canon)
                       (puthash canon t seen-canon)
                       (push cand matches)))))
               (nreverse matches))))
        (let ((table
               (lambda (str pred action)
                 (if (eq action 'metadata)
                     (list 'metadata
                           (cons 'category 'org-rolodex-email)
                           (cons 'affixation-function
                                 (lambda (cands)
                                   (ensure-data)
                                   (org-rolodex--affixate cands ann-table))))
                   (ensure-data)
                   (let ((completion-ignore-case t))
                     (cond
                      ((null action)
                       ;; Support substring/alias/email matching in try-completion
                       ;; so `:exclusive 'no' passes vanilla completion--capf-wrapper
                       ;; while still returning nil on zero matches.
                       (or (try-completion str candidates pred)
                           (when-let* ((matches (substring-matches str pred)))
                             (cond
                              ((cdr matches) str)
                              ((string-equal-ignore-case (car matches) str) t)
                              (t (car matches))))))
                      ((eq action t)
                       (or (all-completions str candidates pred)
                           (unless (string-empty-p str)
                             (substring-matches str pred))))
                      (t
                       (complete-with-action action candidates str pred)))))))
              (exit-fn
               (lambda (str status)
                 (when (memq status '(finished sole exact))
                   (when-let* ((canonical (and alias-map
                                               (gethash str alias-map))))
                     (let ((start (- (point) (length str))))
                       (when (and (>= start (point-min))
                                  (string= (buffer-substring-no-properties
                                            start (point))
                                           str))
                         (delete-region start (point))
                         (insert canonical))))))))
          (list (car bounds) (cdr bounds) table
                :exclusive 'no
                :exit-function exit-fn))))))

(provide 'org-rolodex-message)

;;; org-rolodex-message.el ends here
