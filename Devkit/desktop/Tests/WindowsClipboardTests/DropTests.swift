import XCTest
@testable import WindowsClipboard

final class DropTests: XCTestCase {
    func testURLPriorityAndFallback() {
        let owner = FakeOwner(), url = "https://example.org/a%20b?x=1#c"
        let board = Clipboard(owner)
        XCTAssertTrue(board.copyURL("https://example.org/東京/🚀"))
        XCTAssertEqual(board.url, "https://example.org/東京/🚀")
        XCTAssertTrue(board.copyURL(url))
        XCTAssertEqual(board.url, url)
        XCTAssertEqual(board.text, url)
        owner.offers[.text] = WindowsFormat.text("another label")
        XCTAssertEqual(board.url, url)
        XCTAssertEqual(board.text, "another label")
        owner.offers[.url] = [0xff, 0xda, 0, 0]
        XCTAssertNil(board.url)
        owner.offers[.text] = WindowsFormat.text("tg://resolve?domain=swift")
        XCTAssertEqual(board.url, "tg://resolve?domain=swift")
        XCTAssertFalse(board.copyURL("file:///C:/photo.jpg"))
        XCTAssertFalse(board.copyURL("relative"))
        XCTAssertFalse(board.copyURL("https://"))
        owner.fail = .url
        XCTAssertFalse(board.copyURL(url))
        XCTAssertTrue(owner.offers.isEmpty)
    }

    func testLocalhostFileURLsKeepTheirDrivePaths() throws {
        let paths = [
            ("file://localhost/C:/folder/my%20file.txt", #"C:\folder\my file.txt"#),
            ("file://LOCALHOST/d:/", #"d:\"#),
            ("file://localhost/share/a", #"\\localhost\share\a"#),
            ("file://server/share/a", #"\\server\share\a"#)
        ]
        let board = Clipboard(FakeOwner())
        let decoded = try paths.map { try XCTUnwrap(WindowsFormat.path(XCTUnwrap(URL(string: $0.0)))) }
        XCTAssertTrue(board.copyPaths(decoded))
        XCTAssertEqual(board.paths, paths.map { $0.1 })
    }

    func testDropOrderAndCorruptLists() throws {
        let owner = FakeOwner()
        let board = Clipboard(owner)
        let paths = [#"D:\my #1\🎨.png"#, #"\\host\共享\two.txt"#, #"D:\my #1\🎨.png"#]
        let urls = paths.compactMap(WindowsFormat.fileURL)
        XCTAssertEqual(urls.compactMap(WindowsFormat.path), paths)
        XCTAssertEqual(urls.first?.absoluteString, "file:///D:/my%20%231/%F0%9F%8E%A8.png")
        XCTAssertTrue(board.copyPaths(paths))
        XCTAssertEqual(board.paths, paths)
        let bytes = try XCTUnwrap(owner.offers[.files])
        for index in bytes.indices {
            XCTAssertNil(WindowsFormat.paths(Array(bytes.prefix(index))))
        }
        for (offset, value) in [(0, 2), (0, 21), (3, 255), (16, 0), (21, 216)] {
            var bad = bytes
            bad[offset] = UInt8(value)
            XCTAssertNil(WindowsFormat.paths(bad))
        }
        for path in ["", "relative", "C:local", "C:\\x\0bad", #"\\.\pipe\name"#, #"\\host"#] {
            XCTAssertFalse(board.copyPaths([path]))
        }
        XCTAssertFalse(board.copyPaths(Array(repeating: paths[0], count: 4097)))
        XCTAssertEqual(board.paths, paths)
        XCTAssertTrue(board.copy("replaced"))
        XCTAssertNil(board.paths)
    }
}
