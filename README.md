# Work Log

Cross-platform time-tracking app for construction site crews, with admin approval workflows and a Firebase backend.

**Live demo:** https://worklog-demo-app.web.app

## The problem

Construction crews need a simple way to log hours worked per site/activity. Site admins need to review, approve, correct, and export those hours without manual paperwork or spreadsheets — and without giving up control over what counts as "official" hours.

## What it does

Two roles sharing one Firebase backend:

- **Employees** clock time against configurable site "activities," see their own monthly log, and export it to Excel.
- **Admins** see a live master log across all workers, approve or edit any entry, manage staff accounts and site/activity definitions, and export any worker's month to Excel.
- Shifts that cross midnight are automatically split into two dated log entries so daily totals stay accurate.
- Editing an already-approved entry automatically resets it to "pending approval," so admins always see what actually changed.

## Tech

Flutter (Android/iOS/Windows/web from one codebase), Firebase Authentication, Cloud Firestore, the `excel` package for exports.

## Getting Started

```
flutter pub get
flutter run
```

See `CLAUDE.md` for architecture notes.
