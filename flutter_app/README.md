# AMC Ayzak Sweets (Flutter)

Native Flutter version of the AMC web app. Same screens, same green-cream
design, same Google Drive sync data — web and app share one database.

## Build
Pushing changes under `flutter_app/` triggers GitHub Actions
(`.github/workflows/build-apk.yml`), which builds a release APK
(debug-signed, for private install) and publishes it to the
`apk-latest` GitHub release + workflow artifact.

Local build: copy `logo-c.png` from repo root into `assets/`, then
`flutter create --platforms=android .` once, `flutter build apk --release`.

## Updates
Edit `lib/main.dart`, push, download the new APK from the release and
install over the old one. Data syncs from Google Drive on open.
