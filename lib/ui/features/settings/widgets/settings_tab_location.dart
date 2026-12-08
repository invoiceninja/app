/// The tab of the settings page at [basePath] that [path] is on: `''` for the
/// page's own URL, one of [slugs], or null when [path] is another page's.
///
/// Null is the answer that matters. A page that has been left stays mounted
/// while it animates out, and hears about the new location. Reading any other
/// URL as "no tab, so the first one", it moved to its first tab, and settling
/// there wrote its own URL back: leaving Device Settings from any tab but the
/// first bounced straight back to it. A tab still sliding as the page is left
/// does the same. So a page follows the URL, and writes it, only while the URL
/// is its own.
String? settingsTabSlug(
  String path, {
  required String basePath,
  required Iterable<String> slugs,
}) {
  if (path == basePath) return '';
  if (!path.startsWith('$basePath/')) return null;
  final rest = path.substring(basePath.length + 1);
  return slugs.contains(rest) ? rest : null;
}
