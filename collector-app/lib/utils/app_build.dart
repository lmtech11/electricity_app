/// This build's version, compared with the newest one published on the server so a collector still
/// running an old copy is told to update. Must match the `version:` line in pubspec.yaml; a test
/// (app_build_test.dart) fails the build if the two drift apart.
const kAppVersion = '1.0.6';
const kAppBuild = 7;
