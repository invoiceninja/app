import Foundation
import XCTest

@testable import FolderAccess

/// The folder the After Emailing an Invoice save writes to
/// (docs/after-emailing.md): a bookmark made at the pick resolves later,
/// follows a rename, and refuses a folder that is gone.
final class NinjaFolderAccessTests: XCTestCase {
  private var root: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("ninja-folder-access-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: root)
  }

  private func folder(_ name: String) throws -> URL {
    let url = root.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func canonical(_ path: String) -> String {
    URL(fileURLWithPath: path).resolvingSymlinksInPath().path
  }

  func testABookmarkResolvesToTheFolderAndAccessIsHeldUntilStopped() throws {
    let access = NinjaFolderAccess()
    let invoices = try folder("Invoices")
    let bookmark = try access.bookmark(path: invoices.path)
    XCTAssertFalse(bookmark.isEmpty)

    let started = try XCTUnwrap(access.start(bookmark: bookmark))
    XCTAssertEqual(canonical(started.path), canonical(invoices.path))
    XCTAssertTrue(access.isAccessing(path: started.path))
    // Writable while held.
    let file = URL(fileURLWithPath: started.path).appendingPathComponent("0042.pdf")
    XCTAssertNoThrow(try Data("%PDF".utf8).write(to: file))

    access.stop(path: started.path)
    XCTAssertFalse(access.isAccessing(path: started.path))
  }

  func testARenamedFolderIsFollowed() throws {
    let access = NinjaFolderAccess()
    let before = try folder("Before")
    let bookmark = try access.bookmark(path: before.path)
    let after = root.appendingPathComponent("After", isDirectory: true)
    try FileManager.default.moveItem(at: before, to: after)

    let started = try XCTUnwrap(access.start(bookmark: bookmark))
    XCTAssertEqual(canonical(started.path), canonical(after.path))
    access.stop(path: started.path)
  }

  func testAFolderThatIsGoneIsRefused() throws {
    let access = NinjaFolderAccess()
    let gone = try folder("Gone")
    let bookmark = try access.bookmark(path: gone.path)
    try FileManager.default.removeItem(at: gone)

    XCTAssertNil(access.start(bookmark: bookmark))
  }

  func testABookmarkThatIsNotOneIsRefused() {
    let access = NinjaFolderAccess()
    XCTAssertNil(access.start(bookmark: "not base64 at all"))
    XCTAssertNil(access.start(bookmark: Data("junk".utf8).base64EncodedString()))
  }
}
