# org-rolodex

`org-rolodex` turns plain-text Org files and headings into a searchable, validated address book inside Emacs.

- Store contacts as standalone Org files (level-0 notes) or normal headings inside any Org file, using native Org properties with no separate database
- Jump to any contact or copy emails, phone numbers, and addresses through standard completion (Vertico, Orderless, Marginalia, and Embark work out of the box)
- Insert and complete recipients in `message-mode` (including notmuch, mu4e, Gnus, and org-msg) through the optional `org-rolodex-message` companion
- Catch malformed emails, phones, URLs, birthdays, invisible characters, and duplicate IDs in `*org-rolodex-check*` or headless CI

## Usage

Install `org-rolodex` and point `org-rolodex-files` at your Org files or directories:

```elisp
;; Vanilla Emacs (29.1+)
(use-package org-rolodex
  :vc (:url "https://github.com/cashpw/org-rolodex" :rev :newest)
  :defer t
  :custom (org-rolodex-files '("~/org/contacts")))
;; Doom Emacs (packages.el + config.el)
(package! org-rolodex :recipe (:host github :repo "cashpw/org-rolodex"))
(use-package! org-rolodex :defer t :custom (org-rolodex-files '("~/org/contacts")))
```

When `org-rolodex-files` is `nil`, `org-rolodex-source-files` checks `org-directory` (if bound and an existing directory), then `org-agenda-files` (when already bound and non-nil), then `~/org` (if it exists). Start with `M-x org-rolodex-find` to open a contact or `M-x org-rolodex-check` to validate your address book.

### Commands

| Command | Behavior |
| :--- | :--- |
| `org-rolodex-find` | Prompt for a contact and visit its Org file and heading |
| `org-rolodex-copy-email` | Prompt for a contact email and copy it to the kill ring |
| `org-rolodex-copy-phone` | Prompt for a contact phone number and copy it to the kill ring |
| `org-rolodex-copy-address` | Prompt for a contact mailing address and copy it to the kill ring |
| `org-rolodex-check` | Validate all contacts and open `*org-rolodex-check*` |
| `org-rolodex-check-buffer` | Validate contacts in the current buffer |

All completion readers attach standard completion metadata (`category` and a batch-padded `affixation-function`), so Vertico, Orderless, Marginalia, and Embark work without extra configuration.

### Large Org vaults

For vaults with thousands of Org files, switch to the included `org-rolodex-org-mem` adapter to query the in-memory `org-mem` index instead of scanning disk. `org-rolodex-source-org-mem` waits up to `org-rolodex-org-mem-await-seconds` (default `10`), overlays live scans of in-scope open Org buffers so unsaved edits appear immediately, and parses all `FILETAGS` keywords on level-0 entries:

```elisp
(require 'org-rolodex-org-mem)
(setq org-rolodex-source-function #'org-rolodex-source-org-mem)
```

### Email composition

`org-rolodex-message` depends only on built-in `message.el` and installs zero hooks on load. It works across `message-mode`, `notmuch-message-mode`, `mu4e-compose-mode`, Gnus, `org-msg`, and `compose-mail`:

| Commands | Behavior |
| :--- | :--- |
| `org-rolodex-message-set-to`, `org-rolodex-message-append-to` | Replace or append a contact email in `To` |
| `org-rolodex-message-set-cc`, `org-rolodex-message-append-cc` | Replace or append a contact email in `Cc` |
| `org-rolodex-message-set-bcc`, `org-rolodex-message-append-bcc` | Replace or append a contact email in `Bcc` |

Add header completion inside recipient headers (To, Cc, Bcc, Reply-To, Resent-To, Resent-Cc, and Resent-Bcc); unmatched text falls through to `message-completion-function` or `notmuch-address` (pair with `org-rolodex-source-org-mem` if you enable `corfu-auto` on a large vault):

```elisp
(add-hook 'message-mode-hook
          (lambda ()
            (add-hook 'completion-at-point-functions
                      #'org-rolodex-message-completion-at-point nil t)))
```

### Validation and CI

Run `M-x org-rolodex-check` or `M-x org-rolodex-check-buffer` to inspect issues in `*org-rolodex-check*` (`compilation-mode`, supporting `M-g n` / `M-g p` navigation and `g` or Evil `gr` to re-run), or run batch validation in CI (exiting 1 on errors, 0 otherwise):

```sh
emacs --batch -Q -L /path/to/org-rolodex -l org-rolodex \
  --eval '(setq org-rolodex-files (list "/path/to/contacts"))' \
  -f org-rolodex-check-batch-and-exit
```

Every diagnostic line prints its `[code]`; suppress specific symbols via `org-rolodex-ignored-diagnostics` (for example `'(birthday-active-timestamp name-missing)`):

| Severity | Codes |
| :--- | :--- |
| Errors | `property-empty`, `property-invisible-char`, `email-invalid-syntax`, `phone-invalid-syntax`, `birthday-invalid-date`, `url-invalid-syntax`, `alias-unbalanced-quotes`, `id-duplicate` |
| Warnings | `name-missing`, `property-duplicate-key`, `property-plus-continuation`, `birthday-active-timestamp`, `birthday-future-date`, `email-duplicate`, `email-duplicate-across-contacts`, `phone-duplicate`, `phone-duplicate-across-contacts` |

## Contact format

Mark any level-0 Org file or level-1+ heading with the local tag `:contact:` (customizable via `org-rolodex-tag`). Tag matching is strictly local and never inherits from parent headings.

Level-0 file contact (top-of-file `:PROPERTIES:`, `#+title:`, and `#+filetags:`):

```org
:PROPERTIES:
:ID: 00000000-0000-4000-8000-000000000001
:ROAM_ALIASES: "Janie" "Mom"
:EMAIL: jane@personal.example
:EMAIL_WORK: jane@work.example
:PHONE_CELL_WORK: +1-555-0101
:ADDRESS_HOME: 123 Main St, Springfield, IL 62701
:URL_WEB: https://janedoe.example
:BIRTHDAY: [1990-05-12 Sat]
:COMPANY: Acme Corp
:END:
#+title: Jane Doe
#+filetags: :contact:family:
```

Level-1+ heading contact:

```org
* Alice Smith :contact:
:PROPERTIES:
:ID: 00000000-0000-4000-8000-000000000002
:EMAIL: alice@example.org
:PHONE_WORK: +1-555-0102 ext 204
:BIRTHDAY: --07-19
:END:
```

Contact fields use unprefixed native Org properties (`EMAIL`, `PHONE`, `ADDRESS`, `URL`, and `BIRTHDAY`). Multi-valued fields accept optional underscore labels and numeric suffixes in drawer order so the first entry is primary:

| Property key | Field | Parsed label |
| :--- | :--- | :--- |
| `EMAIL` / `EMAIL_2` | `emails` | `nil` (unlabeled) |
| `EMAIL_WORK` / `EMAIL_WORK_2` | `emails` | `"Work"` |
| `PHONE_CELL_WORK` | `phones` | `"Cell Work"` |

- Birthdays accept `[YYYY-MM-DD [TOKEN] [HH:MM]]`, active `<...>` timestamps, plain `YYYY-MM-DD`, and yearless `--MM-DD` (rejecting year 0 and repeaters)
- Aliases come from `org-rolodex-aliases-property` (default `"ROAM_ALIASES"`) via `split-string-and-unquote`
- Every raw drawer property stays preserved in drawer order and readable via `org-rolodex-contact-property`

## Customization

| Option | Default | Description |
| :--- | :--- | :--- |
| `org-rolodex-files` | `nil` | Org files, directories, or zero-argument function scanned by `org-rolodex-source-files` |
| `org-rolodex-source-function` | `#'org-rolodex-source-files` | Zero-argument function returning a list of `org-rolodex-contact` structs |
| `org-rolodex-tag` | `"contact"` | Local Org tag marking a contact, or `nil` to match all scanned entries |
| `org-rolodex-aliases-property` | `"ROAM_ALIASES"` | Quoted-token alias property name, or `nil` to disable |
| `org-rolodex-file-exclude-regexp` | Syncthing conflicts, lockfiles, `_archive` files | Regexp of file paths excluded from scanning, or `nil` (see docstring for exact pattern) |
| `org-rolodex-ignored-diagnostics` | `nil` | List of diagnostic code symbols suppressed during validation |
| `org-rolodex-org-mem-await-seconds` | `10` | Seconds `org-rolodex-source-org-mem` waits for an active `org-mem` scan |

## Extending org-rolodex

Point `org-rolodex-source-function` at any zero-argument function that constructs contacts through `org-rolodex-parse-entry` (optionally combining `org-rolodex-scan-open-buffers` for unsaved buffers):

```elisp
(setq org-rolodex-source-function
      (lambda ()
        (list (org-rolodex-parse-entry
               :file "/path/to/alice.org" :pos 1 :level 0 :name "Alice Smith"
               :tags '("contact") :properties '(("EMAIL" . "alice@example.org"))))))
```

Query contacts from Elisp with `org-rolodex-all` (accepting an optional predicate), `org-rolodex-by-id`, and `org-rolodex-contact-property`. `org-rolodex-read-email`, `org-rolodex-read-phone`, and `org-rolodex-read-address` return `(:contact CONTACT :label LABEL :value STRING)`:

```elisp
(mapcar (lambda (c)
          (list (org-rolodex-contact-display-name c) (org-rolodex-contact-birthday c)
                (org-rolodex-contact-property c "COMPANY")))
        (org-rolodex-all #'org-rolodex-contact-birthday))
```

## Requirements and repository layout

Core requires GNU Emacs 29.1 or newer, has zero third-party runtime dependencies (`org-rolodex.el` loads neither `org`, `message`, nor `org-mem` at require time), and installs zero hooks, timers, or keybindings on load.

| File | Role |
| :--- | :--- |
| `org-rolodex.el` | Core data model, parser, file source, completion, visit, and validation |
| `org-rolodex-org-mem.el` | Optional lazy-loaded `org-mem` source adapter |
| `org-rolodex-message.el` | Optional `message-mode` header commands and completion-at-point |

## Development

```sh
make check
make check PACKAGE_LINT_DIR=/path/to/package-lint
```

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
