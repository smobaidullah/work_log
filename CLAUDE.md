# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

A Flutter app ("Work Log") for construction/site staff to log work hours and for admins to review, approve, and export them. Backend is Firebase (Cloud Firestore only — no Cloud Functions). Package name is `work_log`; the original template name `flutter_application_1` still lingers in some files (`.iml`, `pubspec.lock` history).

## Commands

- Install dependencies: `flutter pub get`
- Run app (desktop/emulator/device): `flutter run`
- Run all tests: `flutter test`
- Run a single test file: `flutter test test/widget_test.dart`
- Static analysis / lint: `flutter analyze`
- Build Android APK: `flutter build apk`
- Build Windows: `flutter build windows`

Note: `test/widget_test.dart` boots `MyApp` with mocked `SharedPreferences` and checks the logged-out role-selection screen renders. There are no other tests.

## Architecture

### Auth is real Firebase Authentication (email/password)

Both **Admin** (`lib/screens/admin/admin_login.dart`) and **Employee** (`lib/screens/employee/employee_login.dart`) sign in via `FirebaseAuth.instance.signInWithEmailAndPassword`. There is no hardcoded password and no plaintext password field in Firestore anymore — that was a real vulnerability in an earlier version of this app and was deliberately fixed.

After sign-in, role comes from a `users/{uid}` Firestore doc keyed by the Firebase Auth UID (not an auto-generated Firestore ID): `{name, email, role}`. If the doc is missing or `role` doesn't match the login screen used, the app signs the user back out and denies access.

`lib/main.dart`'s `AuthCheck` widget uses `FirebaseAuth.instance.authStateChanges()` as the source of truth for "is someone logged in" — not `SharedPreferences`. On a live session it looks up the `users/{uid}` doc to decide `AdminDashboardPage` vs `EmployeeDashboardPage`. `SharedPreferences` (`currentUserName`, `currentUserDocId`) is still used, but purely as a convenience cache for screens that read it via `_loadUser()`-style calls — it is not the auth gate. Logout calls `FirebaseAuth.instance.signOut()` and clears that cache.

**Creating new staff** (`lib/screens/admin/manage_staff.dart`) creates a Firebase Auth account via a short-lived secondary `FirebaseApp` instance (`Firebase.initializeApp(name: ...)`) — this avoids the client SDK's default behavior of signing out the current admin and signing in as the newly created user, since there's no Cloud Functions backend to do this server-side. The Firestore `users` doc is created with the same ID as the new Auth UID. Editing staff only updates `name`/`role`; email is fixed after creation, and password changes go through `sendPasswordResetEmail` rather than an editable field. Deleting a staff member deletes their `users/{uid}` Firestore doc (which revokes app access, since login requires that doc to exist) but does **not** delete the underlying Firebase Auth account — that requires the Firebase Console or an Admin SDK backend, neither of which this client-only app has.

**Important**: client-side role checks alone don't stop someone from querying Firestore directly with valid Auth credentials. Firestore Security Rules (configured in the Firebase Console, not version-controlled in this repo) must also require `request.auth != null`, otherwise this auth migration only protects the UI, not the data.

### Firestore collections

- `users` — one doc per staff member, **doc ID is the Firebase Auth UID**: `name`, `email`, `role` (`Admin`/`Employee`), `defaultPin`.
- `work_logs` — one doc per shift entry (see below for fields). Split by `workerId`/`workerName` and by month via `dateObject` range queries.
- `sites` — "Activities" admins configure with a `name` and default Actual start/end times (stored as formatted strings, e.g. `"02:00 PM"`).
- `pins` — flat list of PIN code strings staff can attach to a shift.

Older documents in `work_logs`/`sites` may still carry now-unused `tg*` fields (`tgStartTime`, `tgEndTime`, `tgMinutes`, `tgDurationReadable`) from a removed "TG Hours" feature — the app no longer reads or writes them, but they were deliberately left in place in existing Firestore data rather than migrated/deleted.

Almost all Firestore reads/writes go through raw `Map<String, dynamic>` and `StreamBuilder<QuerySnapshot>` calls inline in each screen — there is no repository/service layer.

### Composite indexes are required and version-controlled

`employee_dashboard.dart` and `admin_worker_logs.dart` query `work_logs` with an equality filter on `workerId` plus a range/orderBy on `dateObject`; `admin_home.dart` does the same with `workerName` when `filterName` is set. Firestore requires a composite index for equality+range combos like this — without one, the query fails with `FAILED_PRECONDITION`, and since none of these `StreamBuilder`s check `snapshot.hasError`, the UI just spins forever with no visible error (this bit us once on a freshly created Firebase project — the write succeeded, but the read silently never resolved). The two required indexes are defined in `firestore.indexes.json` and deployed via `firebase deploy --only firestore:indexes` — keep it in sync if you add new equality+range query combos on `work_logs`.

### No model layer — work logs are raw Firestore maps

There is no `WorkLog` class (an earlier, unused `lib/models/work_log_model.dart` was deleted). Every screen reads/writes `work_logs` documents directly as `Map<String, dynamic>`. The activity-name field is called `workType` everywhere it's written (`add_work_page.dart`, `employee_dashboard.dart`'s edit dialog, `admin_worker_logs.dart`'s edit dialog); `admin_home.dart`'s Excel export and DataTable read `data['siteName'] ?? data['workType']` defensively, but `siteName` is never actually written by any screen — treat `workType` as the real field name.

### Only one time track: Actual Hours

Work logs track a single time range per shift: `startTime`/`endTime`/`minutes`/`durationReadable`. A second "TG" (Time Gate) track used to exist app-wide but was deliberately removed (data entry, both dashboards, exports, and site defaults) — see the note above about leftover `tg*` fields in old Firestore documents.

### Time values are formatted strings, parsed via a shared utility

Times are persisted as free-form strings like `"2:00 PM"` or `"14.00"`, not Firestore `Timestamp`s (only the `date`/`dateObject` pair uses a real `Timestamp`, for sorting/range queries). `lib/utils/time_format.dart` centralizes this: `parseTimeString` (string → `TimeOfDay?`), `formatTimeString` (string → standard `"hh:mm a"`), `timeOfDayToMinutes`, `calculateDurationMinutes`, and `formatDurationMinutes`. Every screen that touches work-log times (`admin_home.dart`, `admin_worker_logs.dart`, `employee_dashboard.dart`, `add_work_page.dart`, `manage_sites.dart`) imports this instead of defining its own parser — keep it that way rather than reintroducing per-screen copies.

### Approval workflow

`work_logs` docs carry `isApproved` (missing/absent is treated as `true` for backward compatibility with pre-approval-feature docs) and `isEditedByAdmin`:
- Employees creating or editing a log set `isApproved: false` (edits reset approval).
- Admins editing a log via `admin_worker_logs.dart` set `isApproved: true` and `isEditedByAdmin: true`.
- Admins can also one-tap approve via `_approveLog` without opening the edit dialog.
Unapproved entries render at reduced opacity in both the employee and admin log views.

### Midnight-crossing shifts are split into two documents

`add_work_page.dart`'s `_saveLog` detects when `endTime < startTime` and writes **two** `work_logs` documents instead of one: one from start to `12:00 AM` on the selected date, one from `12:00 AM` to end on the next day (`isMidnightSplitStart`/`isMidnightSplitEnd` flags affect duration math but aren't persisted). Keep this in mind when reasoning about "one log = one Firestore doc."

### Excel export

Both admin (`admin_home.dart`, `admin_worker_logs.dart`) and employee (`employee_dashboard.dart`) screens export the currently displayed month's logs to `.xlsx` via the `excel` package, write to `path_provider`'s app documents directory, then hand off to `share_plus`. Export logic (columns, formatting) is duplicated per-screen rather than shared.

### Per-screen scroll position persistence

`employee_dashboard.dart` and `admin_worker_logs.dart` independently save `ScrollController` offsets to `SharedPreferences` (keyed by `employee_scroll_pos` / `admin_scroll_pos_<workerId>`) and restore them via `addPostFrameCallback` after the first Firestore snapshot loads, guarded by a `_hasRestoredScroll` flag to avoid re-jumping on every rebuild.

### Firebase initialization

`Firebase.initializeApp()` in `main.dart` is called with no explicit `FirebaseOptions` — there is no `firebase_options.dart` (no FlutterFire CLI setup). Platform config instead comes from native files: `android/app/google-services.json` is present; check for equivalent iOS/`GoogleService-Info.plist` before assuming iOS builds work.
