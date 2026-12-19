# Changelog

## v2.2.1
- Fix Escape parsing to return to the parent menu.
- Avoid Bash errexit when selection returns to index zero.
- Incremental navigation repaints only the old and new selection rows.
- Restore terminal cursor visibility when leaving a menu.

## v2.2.0
- Add incremental ANSI menu rendering.

## v2.1.1
- Resolve launcher real path when invoked through /usr/local/bin/lam symlink.

## v2.1.0
- Modular Bash TUI baseline.
