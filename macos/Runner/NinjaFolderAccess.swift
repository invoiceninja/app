import Foundation

/// Keeps a folder the user picked writable across launches of the sandboxed
/// app (docs/after-emailing.md): the open panel grants a folder for this
/// launch only, so the app keeps an app-scoped, security-scoped bookmark of
/// it (the `com.apple.security.files.bookmarks.app-scope` entitlement) and
/// resolves it when it writes there. Foundation only, so
/// native_tests/apple runs it; MainFlutterWindow wires the channel.
final class NinjaFolderAccess {
  /// The URLs this process is accessing now, by the path Dart was given.
  private var accessing: [String: URL] = [:]

  /// A bookmark of [path], base64. Made right after the pick, while the
  /// panel's grant still holds.
  func bookmark(path: String) throws -> String {
    let url = URL(fileURLWithPath: path, isDirectory: true)
    let data = try url.bookmarkData(
      options: [.withSecurityScope],
      includingResourceValuesForKeys: nil,
      relativeTo: nil)
    return data.base64EncodedString()
  }

  /// Resolves [bookmark] and starts access to its folder. Returns the
  /// folder's path now and, when the bookmark was stale (the folder moved
  /// or was renamed), a fresh one to keep instead. Nil when it no longer
  /// resolves to a folder.
  func start(bookmark: String) -> (path: String, refreshed: String?)? {
    guard let data = Data(base64Encoded: bookmark) else { return nil }
    var stale = false
    guard
      let url = try? URL(
        resolvingBookmarkData: data,
        options: [.withSecurityScope, .withoutUI],
        relativeTo: nil,
        bookmarkDataIsStale: &stale)
    else { return nil }
    // Outside the sandbox (tests, a developer build without one) there is
    // nothing to start, and false is not a failure.
    _ = url.startAccessingSecurityScopedResource()
    var isDirectory: ObjCBool = false
    guard
      FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      url.stopAccessingSecurityScopedResource()
      return nil
    }
    accessing[url.path] = url
    var refreshed: String?
    if stale {
      refreshed = try? url.bookmarkData(
        options: [.withSecurityScope],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      ).base64EncodedString()
    }
    return (url.path, refreshed)
  }

  /// Ends the access [start] began for [path].
  func stop(path: String) {
    accessing.removeValue(forKey: path)?.stopAccessingSecurityScopedResource()
  }

  /// Whether access to [path] is held (tests).
  func isAccessing(path: String) -> Bool { accessing[path] != nil }
}
