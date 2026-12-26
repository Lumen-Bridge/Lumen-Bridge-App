/// Version shown in the UI and used by the updater.
///
/// `tools/release_version.py` keeps this in sync with `version:` in
/// `pubspec.yaml`. Betas use X.Y.Z-beta.N. Other suffixes carry the update type (`T`, `S`, `H`, `P`,
/// `F`) and area (`C`, `R`, `L`, `B`), for example `2.5.0-FC1`.
const String appVersionLabel = '3.0.0-beta.1';
