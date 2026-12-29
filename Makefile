EMACS ?= emacs
PACKAGE_LINT_DIR ?=
SELECTOR ?= t

CORE_SRC = org-rolodex.el
OPT_SRC  = org-rolodex-org-mem.el org-rolodex-message.el
ALL_SRC  = $(CORE_SRC) $(OPT_SRC)
TEST_SRC = test/org-rolodex-test.el \
           test/org-rolodex-org-mem-test.el \
           test/org-rolodex-message-test.el

.PHONY: test lint check clean

test:
	$(EMACS) --batch -Q -L . -L test \
	  -l org-rolodex-test \
	  --eval '(let ((sel $(SELECTOR))) (when (or (not (symbolp sel)) (eq sel t) (ert-test-boundp sel)) (ert-run-tests-batch-and-exit sel)))'
	$(EMACS) --batch -Q -L . -L test \
	  -l org-rolodex-org-mem-test \
	  --eval '(let ((sel $(SELECTOR))) (when (or (not (symbolp sel)) (eq sel t) (ert-test-boundp sel)) (ert-run-tests-batch-and-exit sel)))'
	$(EMACS) --batch -Q -L . -L test \
	  -l org-rolodex-message-test \
	  --eval '(let ((sel $(SELECTOR))) (when (or (not (symbolp sel)) (eq sel t) (ert-test-boundp sel)) (ert-run-tests-batch-and-exit sel)))'

lint: clean
	$(EMACS) --batch -Q -L . \
	  --eval '(setq byte-compile-error-on-warn t)' \
	  -f batch-byte-compile $(CORE_SRC)
	$(EMACS) --batch -Q -L . -L test \
	  --eval '(setq byte-compile-error-on-warn t)' \
	  -f batch-byte-compile $(OPT_SRC) $(TEST_SRC)
	@rm -f *.elc test/*.elc
	$(EMACS) --batch -Q \
	  --eval '(progn \
	            (require '\''checkdoc) \
	            (dolist (f '\''($(patsubst %,"%",$(ALL_SRC)))) \
	              (checkdoc-file f)) \
	            (dolist (name (list checkdoc-diagnostic-buffer "*Warnings*")) \
	              (when-let* ((buf (get-buffer name))) \
	                (with-current-buffer buf \
	                  (when (> (buffer-size) 0) \
	                    (princ (buffer-string)) \
	                    (kill-emacs 1))))))'
	@if [ -n "$(PACKAGE_LINT_DIR)" ]; then \
	  $(EMACS) --batch -Q -L "$(PACKAGE_LINT_DIR)" -l package-lint \
	    --eval '(setq package-lint-main-file "org-rolodex.el" \
	                  package-lint-batch-fail-on-warnings t)' \
	    -f package-lint-batch-and-exit $(ALL_SRC); \
	else \
	  echo "Skipping package-lint (set PACKAGE_LINT_DIR=/path/to/package-lint to run)."; \
	fi

check: lint test

clean:
	rm -f *.elc test/*.elc
