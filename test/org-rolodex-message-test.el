;;; org-rolodex-message-test.el --- Tests for org-rolodex-message -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Cash Prokop-Weaver
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Isolated ERT suite for `org-rolodex-message', covering RFC 5322 quoting,
;; header mutation invariants, folded-header completion bounds, `:exclusive'
;; fallback, and alias rewriting.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'org-rolodex-message)

(defmacro org-rolodex-message-test--with-draft (content &rest body)
  "Run BODY in a temporary `message-mode' buffer initialized with CONTENT."
  (declare (indent 1))
  `(with-temp-buffer
     (insert ,content)
     (message-mode)
     (goto-char (point-min))
     ,@body))

;;; RFC 5322 formatting

(ert-deftest org-rolodex-message-test-format-recipient ()
  "Recipient formatter quotes all RFC 5322 specials, preserves UTF-8, and strips newlines."
  (should (equal (org-rolodex-message-format-recipient "Jane Doe" "jane@example.org")
                 "Jane Doe <jane@example.org>"))
  (should (equal (org-rolodex-message-format-recipient nil "jane@example.org")
                 "jane@example.org"))
  (should (equal (org-rolodex-message-format-recipient "   " "jane@example.org")
                 "jane@example.org"))
  (should (equal (org-rolodex-message-format-recipient "José García" "jose@example.org")
                 "José García <jose@example.org>"))
  (should (equal (org-rolodex-message-format-recipient "Doe, Jane" "jane@example.org")
                 "\"Doe, Jane\" <jane@example.org>"))
  (should (equal (org-rolodex-message-format-recipient "Dr. Jane Doe" "jane@example.org")
                 "\"Dr. Jane Doe\" <jane@example.org>"))
  (should (equal (org-rolodex-message-format-recipient "Jane (Acme) Doe" "jane@example.org")
                 "\"Jane (Acme) Doe\" <jane@example.org>"))
  (should (equal (org-rolodex-message-format-recipient "Acme: Sales" "sales@acme.example")
                 "\"Acme: Sales\" <sales@acme.example>"))
  (should (equal (org-rolodex-message-format-recipient "Jane \"JD\" \\ Doe" "jane@example.org")
                 "\"Jane \\\"JD\\\" \\\\ Doe\" <jane@example.org>"))
  (should (equal (org-rolodex-message-format-recipient "Team [Ops]" "ops@example.org")
                 "\"Team [Ops]\" <ops@example.org>"))
  ;; Prevent header injection via CR/LF.
  (should (equal (org-rolodex-message-format-recipient "Jane\r\nBcc: evil@example.org"
                                                       "jane@example.org\n")
                 "\"Jane Bcc: evil@example.org\" <jane@example.org>")))

;;; Header set and append invariants

(ert-deftest org-rolodex-message-test-forwarded-body-no-leak ()
  "Appending `Cc' never reads a forwarded `Cc:' header from the message body."
  (org-rolodex-message-test--with-draft
      (concat "From: Me <me@example.org>\n"
              "To: Alice <alice@example.org>\n"
              "Subject: Fwd: Hello\n"
              mail-header-separator "\n"
              "Forwarded message:\n"
              "Cc: leaked-body@example.org\n")
    (let ((kill-ring '("keep-me")))
      (org-rolodex-message-append-header "Cc" "Bob <bob@example.org>")
      (should (equal kill-ring '("keep-me")))
      (let ((hdrs (save-restriction
                    (message-narrow-to-headers-or-head)
                    (buffer-string))))
        (should (string-search "Cc: Bob <bob@example.org>\n" hdrs))
        (should-not (string-search "leaked-body@example.org" hdrs))
        ;; Canonical order: From -> To -> Cc -> Subject.
        (should (< (string-search "From:" hdrs)
                   (string-search "To:" hdrs)
                   (string-search "Cc:" hdrs)))))))

(ert-deftest org-rolodex-message-test-preserve-slot-trailing-comma-and-narrowed ()
  "Header mutators preserve existing slot, strip trailing commas, and handle narrowing."
  (org-rolodex-message-test--with-draft
      (concat "From: Me <me@example.org>\n"
              "Subject: Hi\n"
              "To: Alice <alice@example.org>, \n"
              "CC: Dup <dup@example.org>\n"
              mail-header-separator "\n"
              "Body\n")
    (let ((kill-ring '("intact")))
      ;; Narrow to body before mutating to prove widening protects headers.
      (save-restriction
        (goto-char (point-min))
        (search-forward mail-header-separator)
        (narrow-to-region (point) (point-max))
        (org-rolodex-message-append-header "To" "Bob <bob@example.org>")
        (org-rolodex-message-set-header "Cc" "Cara <cara@example.org>")
        (org-rolodex-message-set-header "Bcc" "Dan <dan@example.org>"))
      (should (equal kill-ring '("intact")))
      (let ((txt (buffer-string)))
        ;; Existing `To:' stayed below `Subject:' and stripped trailing `, '.
        (should (< (string-search "From:" txt)
                   (string-search "Subject:" txt)
                   (string-search "To: Alice <alice@example.org>, Bob <bob@example.org>\n" txt)))
        (should (string-search "Cc: Cara <cara@example.org>\n" txt))
        (should-not (string-search "CC: Dup" txt))
        (should (string-search "Bcc: Dan <dan@example.org>\n" txt))))))

(ert-deftest org-rolodex-message-test-guards-and-empty-header ()
  "Guards reject non-message buffers and missing separators; empty headers append cleanly."
  (with-temp-buffer
    (should-error (org-rolodex-message-set-header "To" "a@example.org")
                  :type 'user-error))
  (org-rolodex-message-test--with-draft
      "From: Me <me@example.org>\nTo: \n"
    (should-error (org-rolodex-message-set-header "To" "a@example.org")
                  :type 'user-error))
  (org-rolodex-message-test--with-draft
      (concat "From: Me <me@example.org>\n"
              "To: \n"
              mail-header-separator "\n")
    (org-rolodex-message-append-header "To" "Alice <alice@example.org>")
    (should (string-search "To: Alice <alice@example.org>\n" (buffer-string)))))

(ert-deftest org-rolodex-message-test-interactive-commands ()
  "Interactive set/append commands update `To', `Cc', and `Bcc'."
  (let* ((alice (org-rolodex-contact-create
                 :name "Alice Smith"
                 :emails '(("Work" . "alice@work.example"))))
         (bob (org-rolodex-contact-create
               :name "Doe, Bob"
               :emails '(("Work" . "bob@work.example"))))
         (org-rolodex-source-function (lambda () (list alice bob))))
    (org-rolodex-message-test--with-draft
        (concat "From: Me <me@example.org>\n"
                mail-header-separator "\n")
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_p tbl &rest _r) (car (all-completions "" tbl)))))
        (org-rolodex-message-set-to)
        (org-rolodex-message-set-cc)
        (org-rolodex-message-set-bcc))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_p tbl &rest _r) (cadr (all-completions "" tbl)))))
        (org-rolodex-message-append-to)
        (org-rolodex-message-append-cc)
        (org-rolodex-message-append-bcc))
      (let ((txt (buffer-string)))
        (should (string-search
                 "To: Alice Smith <alice@work.example>, \"Doe, Bob\" <bob@work.example>\n"
                 txt))
        (should (string-search
                 "Cc: Alice Smith <alice@work.example>, \"Doe, Bob\" <bob@work.example>\n"
                 txt))
        (should (string-search
                 "Bcc: Alice Smith <alice@work.example>, \"Doe, Bob\" <bob@work.example>\n"
                 txt))))))

;;; Folded-header quote-aware capf, `:exclusive 'no', and alias rewrite

(ert-deftest org-rolodex-message-test-capf-bounds-and-lazy-load ()
  "Capf computes folded quote-aware bounds and performs zero I/O until queried."
  (let ((source-calls 0))
    (let ((org-rolodex-source-function
           (lambda () (setq source-calls (1+ source-calls)) nil)))
      ;; Outside recipient header (Subject and body) returns nil.
      (org-rolodex-message-test--with-draft
          (concat "From: Me <me@example.org>\n"
                  "Subject: Hello\n"
                  mail-header-separator "\n"
                  "To: Body\n")
        (search-forward "Hello")
        (should-not (org-rolodex-message-completion-at-point))
        (search-forward "Body")
        (should-not (org-rolodex-message-completion-at-point)))
      ;; Folded multiline header with quoted commas and escaped quotes.
      (org-rolodex-message-test--with-draft
          (concat "To: \"Doe, Jane\" <jane@example.org>,\n"
                  "  \"Bob \\\"B\\\", Roe\" <bob@example.org>, al\n"
                  mail-header-separator "\n")
        (search-forward ", al")
        (let ((res (org-rolodex-message-completion-at-point)))
          (should res)
          (should (equal (buffer-substring-no-properties (nth 0 res) (nth 1 res))
                         "al"))
          ;; Returning capf bounds must not have loaded contacts yet.
          (should (= source-calls 0))))
      ;; Inside an open quoted display name containing a comma.
      (org-rolodex-message-test--with-draft
          (concat "Cc: \"Doe, Ja\n"
                  mail-header-separator "\n")
        (search-forward "Ja")
        (let ((res (org-rolodex-message-completion-at-point)))
          (should res)
          (should (equal (buffer-substring-no-properties (nth 0 res) (nth 1 res))
                         "\"Doe, Ja")))))))

(ert-deftest org-rolodex-message-test-capf-alias-rewrite-and-exclusive-fallthrough ()
  "Capf completes names/aliases/emails, rewrites aliases, and falls through on misses."
  (let* ((jane (org-rolodex-contact-create
                :name "Jane Doe"
                :aliases '("Mom")
                :emails '(("Work" . "jane@work.example"))))
         (org-rolodex-source-function (lambda () (list jane))))
    ;; 1. Lowercase alias matches and `:exit-function' rewrites to canonical Name.
    (org-rolodex-message-test--with-draft
        (concat "To: mom\n" mail-header-separator "\n")
      (search-forward "mom")
      (let ((completion-at-point-functions
             (list #'org-rolodex-message-completion-at-point)))
        (completion-at-point)
        (should (string-search "To: Jane Doe <jane@work.example>\n"
                               (buffer-string)))))
    ;; 2. Substring/email match works under vanilla `:exclusive 'no'.
    (org-rolodex-message-test--with-draft
        (concat "To: jane@\n" mail-header-separator "\n")
      (search-forward "jane@")
      (let ((completion-at-point-functions
             (list #'org-rolodex-message-completion-at-point)))
        (completion-at-point)
        (should (string-search "To: Jane Doe <jane@work.example>\n"
                               (buffer-string)))))
    ;; 3. Unmatched input falls through cleanly to next capf (`:exclusive 'no').
    (org-rolodex-message-test--with-draft
        (concat "To: Zara\n" mail-header-separator "\n")
      (search-forward "Zara")
      (let* ((fallback-called nil)
             (fallback-capf
              (lambda ()
                (setq fallback-called t)
                (list (- (point) 4) (point) '("Zara <zara@fallback.example>"))))
             (completion-at-point-functions
              (list #'org-rolodex-message-completion-at-point fallback-capf)))
        (completion-at-point)
        (should fallback-called)
        (should (string-search "To: Zara <zara@fallback.example>\n"
                               (buffer-string)))))))

(provide 'org-rolodex-message-test)

;;; org-rolodex-message-test.el ends here
