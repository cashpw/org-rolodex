# org-rolodex

Plain-text Org contact format, pure parser, completion-driven lookup, and validation for GNU Emacs.

- Zero third-party dependencies in core (`org-rolodex.el` loads neither `org`, `message`, nor `org-mem` at require time)
- Zero hooks or keybindings installed on load
- Works with both level-0 file notes (top-of-file `:PROPERTIES:`, `#+title:`, `#+filetags:`) and level-1+ Org headings
- Optional `org-mem` adapter (`org-rolodex-org-mem.el`) for fast queries across large Org vaults
- Optional `message-mode` companion (`org-rolodex-message.el`) for `To`/`Cc`/`Bcc` commands and header completion

## On-disk Org format

Mark any level-0 Org file or level-1+ heading with the local tag `:contact:` (customizable via `org-rolodex-tag`). Tag matching is strictly local and never inherits from parent headings.

### Level-0 file contact

```org
:PROPERTIES:
:ID: 00000000-0000-4000-8000-000000000001
:ROAM_ALIASES: "Janie" "Mom"
:EMAIL: jane@personal.example
:EMAIL_WORK: jane@work.example
:PHONE_CELL: +1-555-0100
:PHONE_CELL_WORK: +1-555-0101
:ADDRESS_HOME: 123 Main St, Springfield, IL 62701
:URL_WEB: https://janedoe.example
:BIRTHDAY: [1990-05-12 Sat]
:COMPANY: Acme Corp
:END:
#+title: Jane Doe
#+filetags: :contact:family:
```

### Level-1+ heading contact

```org
* Alice Smith :contact:
:PROPERTIES:
:ID: 00000000-0000-4000-8000-000000000002
:EMAIL: alice@example.org
:PHONE_WORK: +1-555-0102 ext 204
:BIRTHDAY: --07-19
:END:
```

### Property labeling rules

Contact fields use unprefixed native Org properties (`EMAIL`, `PHONE`, `ADDRESS`, `URL`, and `BIRTHDAY`). Multi-valued fields support optional underscore labels and numeric suffixes, kept in drawer order so the first entry is the primary value:

| Property key | Field | Parsed label |
| :--- | :--- | :--- |
| `EMAIL` | `emails` | `nil` (unlabeled) |
| `EMAIL_2` | `emails` | `nil` (unlabeled) |
| `EMAIL_WORK` | `emails` | `"Work"` |
| `EMAIL_WORK_2` | `emails` | `"Work"` |
| `PHONE_CELL_WORK` | `phones` | `"Cell Work"` |

The parser ignores keys with trailing or repeated underscores (such as `EMAIL_` or `EMAIL_WORK__2`) as typed fields and leaves them untouched in raw `properties`.

- Birthdays accept `[YYYY-MM-DD]`, `[YYYY-MM-DD TOKEN]`, `[YYYY-MM-DD TOKEN HH:MM]`, `<...>`, `YYYY-MM-DD`, and yearless `--MM-DD` under Gregorian leap-year rules (the parser rejects year `0000` and Org repeaters)
- The parser reads aliases from `org-rolodex-aliases-property` (default `"ROAM_ALIASES"`) via `split-string-and-unquote`
- The `properties` slot of `org-rolodex-contact` preserves every drawer property in drawer order, readable via `org-rolodex-contact-property`

## Install

Requires GNU Emacs 29.1 or newer.

### Vanilla Emacs (29.1+)

```elisp
(use-package org-rolodex
  :vc (:url "https://github.com/cashpw/org-rolodex"
       :rev :newest)
  :custom
  (org-rolodex-files '("~/org/contacts"))
  :commands (org-rolodex-find
             org-rolodex-copy-email
             org-rolodex-copy-phone
             org-rolodex-copy-address
             org-rolodex-check
             org-rolodex-check-buffer))
```

### Doom Emacs

```elisp
;; packages.el
(package! org-rolodex
  :recipe (:host github
           :repo "cashpw/org-rolodex"))

;; config.el
(use-package! org-rolodex
  :custom
  (org-rolodex-files '("~/org/contacts"))
  :commands (org-rolodex-find
             org-rolodex-copy-email
             org-rolodex-copy-phone
             org-rolodex-copy-address
             org-rolodex-check
             org-rolodex-check-buffer))
```

When `org-rolodex-files` is `nil`, `org-rolodex-source-files` checks `org-directory` (if bound and an existing directory), then `org-agenda-files` (when already bound and non-nil), then `~/org` (if it exists).

## Commands

| Command | Description |
| :--- | :--- |
| `org-rolodex-find` | Prompt for a contact and visit its Org file and heading |
| `org-rolodex-copy-email` | Prompt for a contact email and copy it to the kill ring |
| `org-rolodex-copy-phone` | Prompt for a contact phone number and copy it to the kill ring |
| `org-rolodex-copy-address` | Prompt for a contact mailing address and copy it to the kill ring |
| `org-rolodex-check` | Validate all contacts and open `*org-rolodex-check*` |
| `org-rolodex-check-buffer` | Validate contacts in the current buffer |

All completion readers (`org-rolodex-read-contact`, `org-rolodex-read-email`, `org-rolodex-read-phone`, `org-rolodex-read-address`) attach standard completion metadata (`category` and a batch-padded `affixation-function`), so Vertico, Orderless, Marginalia, and Embark work without extra configuration.

## Large Org vaults (`org-rolodex-org-mem`)

For vaults with thousands of Org files, switch `org-rolodex-source-function` to `org-rolodex-source-org-mem` to query the in-memory `org-mem` index instead of scanning disk:

```elisp
(setq org-rolodex-source-function #'org-rolodex-source-org-mem)
```

`org-rolodex-source-org-mem` waits for any active scan up to `org-rolodex-org-mem-await-seconds` (default `10`), overlays live scans of in-scope open Org buffers (so unsaved edits appear immediately), and parses all `FILETAGS` keywords on level-0 entries.

## Email composition (`org-rolodex-message`)

`org-rolodex-message` depends only on built-in `message.el` and installs no hooks on load. It works across `message-mode`, `notmuch-message-mode`, `mu4e-compose-mode`, Gnus, `org-msg`, and `compose-mail`.

| Command | Description |
| :--- | :--- |
| `org-rolodex-message-set-to` | Replace `To` with a selected contact email |
| `org-rolodex-message-append-to` | Append a selected contact email to `To` |
| `org-rolodex-message-set-cc` | Replace `Cc` with a selected contact email |
| `org-rolodex-message-append-cc` | Append a selected contact email to `Cc` |
| `org-rolodex-message-set-bcc` | Replace `Bcc` with a selected contact email |
| `org-rolodex-message-append-bcc` | Append a selected contact email to `Bcc` |

Enable opt-in completion inside recipient headers (`To`, `Cc`, `Bcc`, `Reply-To`, `Resent-To`, `Resent-Cc`, `Resent-Bcc`); unmatched text falls through to `message-completion-function` or `notmuch-address`:

```elisp
(add-hook 'message-mode-hook
          (lambda ()
            (add-hook 'completion-at-point-functions
                      #'org-rolodex-message-completion-at-point nil t)))
```

If you use `corfu-auto` with a large vault, pair header completion with `org-rolodex-source-org-mem` so completions read from memory rather than scanning disk.

## Validation and CI

Run `M-x org-rolodex-check` to validate every contact or `M-x org-rolodex-check-buffer` to validate the current buffer. The `*org-rolodex-check*` buffer derives from `compilation-mode`, supporting `M-g n` / `M-g p` navigation and `g` (or Evil `gr`) to re-run the check.

Run batch validation in CI (exiting 1 on errors, 0 otherwise):

```sh
emacs --batch -Q -L /path/to/org-rolodex \
  -l org-rolodex \
  --eval '(setq org-rolodex-files (list "/path/to/contacts"))' \
  -f org-rolodex-check-batch-and-exit
```

### Diagnostic codes

| Code | Severity | Meaning |
| :--- | :--- | :--- |
| `property-empty` | error | Contact schema property has an empty value |
| `property-invisible-char` | error | Property value contains an invisible Unicode or control character (`U+XXXX`) |
| `email-invalid-syntax` | error | Email address fails strict `local@domain` syntax (or uses angle brackets) |
| `phone-invalid-syntax` | error | Phone number has disallowed characters, invalid extension, or fewer than 3 or more than 15 digits |
| `birthday-invalid-date` | error | Birthday fails format rules, uses year 0, has an invalid calendar day, or includes a repeater |
| `url-invalid-syntax` | error | URL lacks a valid RFC 3986 scheme or an `http`/`https` host |
| `alias-unbalanced-quotes` | error | Alias property fails `split-string-and-unquote` |
| `id-duplicate` | error | Two or more contacts share the same non-empty `:ID:` |
| `name-missing` | warning | Contact has no `#+title:` or heading title |
| `property-duplicate-key` | warning | Contact drawer repeats the same property key |
| `property-plus-continuation` | warning | Property uses `:KEY+:` continuation syntax |
| `birthday-active-timestamp` | warning | Birthday uses an active `<...>` Org timestamp instead of `[...]` |
| `birthday-future-date` | warning | Full `YYYY-MM-DD` birthday lies after today |
| `email-duplicate` | warning | Contact lists the same email address more than once |
| `email-duplicate-across-contacts` | warning | Multiple contacts share the same email address |
| `phone-duplicate` | warning | Contact lists the same normalized phone number more than once |
| `phone-duplicate-across-contacts` | warning | Multiple contacts share the same normalized phone number |

Suppress specific codes with `org-rolodex-ignored-diagnostics`:

```elisp
(setq org-rolodex-ignored-diagnostics '(birthday-active-timestamp name-missing))
```

## Customization

| Option | Default | Description |
| :--- | :--- | :--- |
| `org-rolodex-files` | `nil` | Org files, directories, or 0-arg function scanned by `org-rolodex-source-files` |
| `org-rolodex-source-function` | `#'org-rolodex-source-files` | 0-arg function returning a list of `org-rolodex-contact` structs |
| `org-rolodex-tag` | `"contact"` | Local Org tag marking a contact, or `nil` to match all scanned entries |
| `org-rolodex-aliases-property` | `"ROAM_ALIASES"` | Quoted-token alias property name, or `nil` to disable |
| `org-rolodex-file-exclude-regexp` | `"\\.sync-conflict-\\|/\\.#\\|_archive\\(\\.org\\)?\\'"` | Regexp of file paths excluded from scanning, or `nil` |
| `org-rolodex-ignored-diagnostics` | `nil` | List of diagnostic code symbols suppressed during validation |
| `org-rolodex-org-mem-await-seconds` | `10` | Seconds `org-rolodex-source-org-mem` waits for an active `org-mem` scan |

## Extending `org-rolodex`

### Custom source backend

Set `org-rolodex-source-function` to any zero-argument function that constructs contacts through `org-rolodex-parse-entry` (optionally combining `org-rolodex-scan-open-buffers` for live unsaved buffers):

```elisp
(defun my-rolodex-source ()
  (list (org-rolodex-parse-entry
         :file "/path/to/alice.org"
         :pos 1
         :level 0
         :name "Alice Smith"
         :tags '("contact")
         :properties '(("EMAIL" . "alice@example.org")))))

(setq org-rolodex-source-function #'my-rolodex-source)
```

### Querying contacts from Elisp

`org-rolodex-all` accepts an optional contact predicate, `org-rolodex-read-{email,phone,address}` return `(:contact CONTACT :label LABEL :value STRING)`, and `org-rolodex-contact-property` reads arbitrary raw drawer fields:

```elisp
(mapcar (lambda (contact)
          (list (org-rolodex-contact-display-name contact)
                (org-rolodex-contact-birthday contact)
                (org-rolodex-contact-property contact "COMPANY")))
        (org-rolodex-all #'org-rolodex-contact-birthday))
```

## Package layout

| File | Role |
| :--- | :--- |
| `org-rolodex.el` | Zero-dependency core: data model, parser, file source, completion, visit, validation |
| `org-rolodex-org-mem.el` | Optional `org-mem` source adapter |
| `org-rolodex-message.el` | Optional `message-mode` header commands and completion-at-point |

## Development

```sh
make check
make check PACKAGE_LINT_DIR=/path/to/package-lint
```

## License

GNU General Public License v3.0 or later. See [LICENSE](LICENSE).
