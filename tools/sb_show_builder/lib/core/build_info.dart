/// Which build this is. CI passes these with --dart-define (see
/// .github/workflows/build-show-builder.yml); a local `flutter run` shows "dev".
library;

const appName = 'SB Show Builder';

/// Full commit hash the app was built from, or '' for a local build.
const gitSha = String.fromEnvironment('GIT_SHA');

/// UTC build date, YYYY-MM-DD, or ''.
const buildDate = String.fromEnvironment('BUILD_DATE');

/// Branch or tag the build came from (e.g. "main", "show-builder-v1.0.0").
const buildRef = String.fromEnvironment('BUILD_REF');

const repoUrl = 'https://github.com/computergeek1507/sb_pixel_16';

String get shortSha => gitSha.length > 7 ? gitSha.substring(0, 7) : gitSha;

/// "v1.0.0" for a release tag, otherwise the branch name, or "dev" locally.
String get buildChannel {
  if (buildRef.startsWith('show-builder-v')) {
    return 'v${buildRef.substring('show-builder-v'.length)}';
  }
  return buildRef.isEmpty ? 'dev' : buildRef;
}

/// Short one-liner, e.g. "main · 1a2b3c4" or "dev".
String get buildLabel =>
    gitSha.isEmpty ? buildChannel : '$buildChannel · $shortSha';

/// Written into exported files so a card can be traced back to its build.
/// ASCII only: it goes into the FSEQ header, which other tools display.
String get generatorTag => gitSha.isEmpty
    ? '$appName $buildChannel'
    : '$appName $buildChannel $shortSha';

String? get commitUrl => gitSha.isEmpty ? null : '$repoUrl/commit/$gitSha';
