import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class RuntimeParserTests: XCTestCase {
    func testMetadataJSONChecksDuplicateKeysSeparatorsAndNumberKinds() {
        func decode(_ text: String, unique: Bool = false, strict: Bool = false) -> Value? {
            LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 4096, maxNodes: 64, uniqueKeys: unique, strict: strict)
        }
        for text in [#"{"a":1,"a":2}"#, #"{"a":1,"\u0061":2}"#, #"{"x":{"b":[],"b":null}}"#, #"[{"k":1,"k":1}]"#] {
            XCTAssertNil(decode(text, unique: true), text)
        }
        XCTAssertEqual(decode(#"{"a":1,"a":2}"#, unique: false), .record(LoomRecord(["a": .int(1)])))
        XCTAssertNotNil(decode(#"{"a":{"a":1},"b":[{"a":1},{"a":2}]}"#, unique: true))
        for text in [#"[1, ]"#, #"{"a":[],}"#, #"[{"a":1,"\u0061":2}]"#] {
            XCTAssertNil(decode(text, strict: true))
            XCTAssertNotNil(LoomJSON.parse(text))
        }
        XCTAssertEqual(decode("[{},[],1,1.0,1e0,-0.0]", strict: true), .list([.record([:]), .list([]), .int(1), .double(1), .double(1), .double(0)]))
    }

    func testJSONKeepsExactIntegersAndDecodesUnicode() {
        let json = #"{"n":9223372036854775807.0,"values":[-9.223372036854775808e18,1e-9,1.0002e4],"value":"A\u0000\uD83D\uDE42\\\t"}"#
        let expected = Value.record([
            "n": .int(Int.max),
            "values": .list([.int(Int.min), .double(1e-9), .int(10002)]),
            "value": .string("A\0🙂\\\t")
        ])
        XCTAssertEqual(LoomJSON.parse(json), expected)
        XCTAssertEqual(LoomJSON.parse("\u{feff}" + json), expected)
        XCTAssertEqual(LoomJSON.parse(#"{"a":1,"a":2,}"#), .record(["a": .int(1)]))
    }

    func testJSONIntegerTokensAtTheNativeRangeAndInDecimalForms() {
        for token in ["0", "-0", "-9", "42", "1234567890123456789", "-9223372036854775808", "9223372036854775807",
                      "-9223372036854775809", "9223372036854775808", "18446744073709551615", "18446744073709551616", "1.25", "10e-3"] {
            XCTAssertEqual(LoomJSON.parse(token), Int(token).map(Value.int) ?? Double(token).map(Value.double), token)
        }
        XCTAssertEqual(LoomJSON.parse("18446744073709551610e-1"), .int(1_844_674_407_370_955_161))
        XCTAssertEqual(LoomJSON.parse("-0.0e-5"), .int(0))
    }

    func testJSONRejectsIncompleteBytesAndKeepsRuntimeBudget() {
        let valid = Data(#"["\uFEFF","å",true,null,-1.25e4,{"a":"\n"}]"#.utf8)
        for size in 0..<valid.count {
            guard let text = String(data: valid.prefix(size), encoding: .utf8) else { continue }
            XCTAssertNil(LoomJSON.parse(text), text)
        }
        for text in ["000", "-01", "9223372036854775807e", "9223372036854775807.", #"01"#, #"-"#, #"1."#,
                     #"1e-"#, #""\uD83D\u0023""#, #""\uDC00""#, #"[0,,]"#, #"[0]{}"#, #"1e999"#] {
            XCTAssertNil(LoomJSON.parse(text), text)
        }
        for index in valid.indices {
            for byte: UInt8 in 0...255 {
                var mutation = valid
                mutation[index] = byte
                guard let text = String(data: mutation, encoding: .utf8) else { continue }
                XCTAssertEqual(LoomJSON.parse(text), LoomJSON.decodeUTF8(mutation, maxBytes: 256, maxNodes: 64))
            }
        }
    }

    func testGIDsRefuseMalformedAndOverBudgetRuns() {
        func decode(_ bytes: [UInt8], count: Int = 1) -> [UInt32]? {
            LoomGIDPayload.decode(Data(bytes).base64EncodedString(), count: count)
        }
        XCTAssertEqual(decode([2, 255, 255, 255, 255, 15], count: 2), [UInt32.max, UInt32.max])
        XCTAssertEqual(decode([1, 0, 2, 12], count: 3), [0, 12, 12])
        XCTAssertEqual(decode([1, 255, 255, 255, 255, 15, 2, 0, 1, 128, 1], count: 4), [UInt32.max, 0, 0, 128])
        XCTAssertNil(decode([1, 7, 1, 128], count: 2))
        for bytes: [UInt8] in [[], [0, 1], [2, 1], [1, 128], [1, 128, 128, 128, 128, 16], [1, 3, 1, 4], [1, 0, 0]] {
            XCTAssertNil(decode(bytes))
        }
        XCTAssertNil(LoomGIDPayload.decode("AAA=", count: Int.max))
    }

    func testShortGIDPayloadsKeepTheirRuns() {
        for runs in 1...10 {
            let gids = (1...runs).map { UInt8($0) }
            let bytes = Data(gids.flatMap { [2, $0] })
            XCTAssertEqual(LoomGIDPayload.decode(bytes.base64EncodedString(), count: runs * 2), gids.flatMap { [UInt32($0), UInt32($0)] }, "\(bytes.count) bytes")
        }
    }

    func testTextFilterKeepsDistinctUnicodePatternSpellings() {
        for (first, second) in [("\u{00E9}", "e\u{0301}"), ("o\u{0308}", "\u{00F6}")] {
            for _ in 0..<2 {
                XCTAssertTrue(LoomTextFilter.allows(first, first))
                XCTAssertTrue(LoomTextFilter.allows(second, second))
                XCTAssertFalse(LoomTextFilter.allows(first, second))
                XCTAssertFalse(LoomTextFilter.allows(second, first))
            }
        }
    }

    func testTextFilterAcceptsOnlyCompleteRepeats() {
        XCTAssertTrue(LoomTextFilter.allows("ab|c", "abcab"))
        XCTAssertFalse(LoomTextFilter.allows("ab|c", "abca"))
        XCTAssertFalse(LoomTextFilter.allows("[0-9]*", "a"))
        XCTAssertTrue(LoomTextFilter.allows("[", "unchanged"))
        XCTAssertTrue(LoomTextFilter.allows("[0-9]", "42\n"))
        XCTAssertTrue(LoomTextFilter.allows("[#0-9a-fA-F]", "#a1F"))
        XCTAssertFalse(LoomTextFilter.allows("[#0-9a-fA-F]", "#g"))
        XCTAssertTrue(LoomTextFilter.allows("[^\\n\\r]", "one line"))
        XCTAssertFalse(LoomTextFilter.allows("[^\\n\\r]", "two\nlines"))
        XCTAssertTrue(LoomTextFilter.allows("[0-9.,]", "1,5.0"))
        XCTAssertFalse(LoomTextFilter.allows("[0-9.]", "1,5"))
    }

    func testExpansionStopsAtTheReaderNodeLimit() throws {
        func doubling(_ levels: Int, _ leaf: String, _ body: (String) -> String) -> String {
            let components = (1..<levels).map { "component C\($0)() { \(body("C\($0 - 1)")) }\n" }
            return "component C0() { \(leaf) }\n" + components.joined() + "C\(levels - 1)() { Text(\"a\") }"
        }
        let patterns: [(name: String, source: (Int) -> String)] = [
            ("component C0", { doubling($0, "Text(\"a\")") { "VStack { \($0)()\n\($0)() }" } }),
            ("component C0", { doubling($0, "") { "\($0)()\n\($0)()" } }),
            ("slot content", { doubling($0, "content") { "\($0)() { content\ncontent }" } })
        ]
        for (index, pattern) in patterns.enumerated() {
            XCTAssertThrowsError(try LoomCompiler.compile(pattern.source(20)), "pattern \(index)") { error in
                let error = error as? CompileError
                XCTAssertEqual(error?.message, "\(pattern.name) expands the document to more than 200000 views", "pattern \(index)")
                XCTAssertGreaterThan(error?.line ?? 0, 0, "pattern \(index)")
            }
            XCTAssertNoThrow(try Document(data: LoomCompiler.compile(pattern.source(10)).encoded()), "pattern \(index)")
        }
    }

    func testExpansionJustUnderTheReaderNodeLimitIsRead() throws {
        let items = "[" + (0..<256).map(String.init).joined(separator: ", ") + "]"
        func grid(_ views: Int) -> String {
            "VStack { inline for a in \(items) { inline for b in \(items) { " + String(repeating: "Text(\"a\")\n", count: views) + "} } }"
        }
        let document = try LoomCompiler.compile(grid(3))
        XCTAssertEqual(document.nodes.count, 196_609)
        XCTAssertEqual(try Document(data: document.encoded()).nodes.count, 196_609)
        XCTAssertThrowsError(try LoomCompiler.compile(grid(4))) { error in
            XCTAssertEqual((error as? CompileError)?.message, "inline for expands the document to more than 200000 views")
        }
    }

    func testLargeDrawingCompilesUpToTheSourceLimit() throws {
        let size = VectorLimits.app.maxSourceBytes - 100_000
        let text = String(repeating: "a", count: size), group = "<g fill='red' data-x='\(text.prefix(9000))'/>"
        for drawing in ["<svg data-x='\(text)'/>", "<svg><g data-x='\(text)'/></svg>", "<svg>\(String(repeating: group, count: size / 9100))</svg>"] {
            var steps = drawing.utf8.count >> 2
            _ = try LoomSVG.compile(drawing, limits: .app, steps: &steps)
            XCTAssertLessThan(steps, 10_000_000)
        }
    }

    func testStepsOfTheLastFigureOfADrawingCount() {
        let attributes = (0..<200).map { "a\($0)=''" }.joined(separator: " ")
        XCTAssertNoThrow(try LoomSVG.compile("<svg viewBox='0 0 9 9'><g \(attributes)/></svg>"))
    }

    func testStyleDeclarationsDoNotUseTheLimitOfTheMatching() throws {
        let sheet = "<style>\(String(repeating: "rect{fill:red}", count: 65))</style>"
        XCTAssertNoThrow(try LoomSVG.compile("<svg viewBox='0 0 9 9'>\(sheet)\(String(repeating: "<rect/>", count: 1200))</svg>", limits: .untrusted))
    }

}
