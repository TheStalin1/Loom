import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class FastTreeTests: XCTestCase {
    static let expressions = [
        "(phase + i) % 3 == 0 ? 1 : 0.4",
        "\"\\(tick + i) s\"",
        "\"\\(it.name) — \\(it.status) \\(n + it.id * 2)\"",
        "it.online ? (it.id > 3 ? \"a\" : \"b\") : \"\\(it.name)!\"",
        "!(it.online) ? -it.id : -(n * 2.5)",
        "contains(lower(s), upper(t))",
        "contains(rec, it.name)",
        "contains(list, phase)",
        "s + \" \" + t",
        "it.tags.count > 1 ? it.tags.first : it.missing ?? \"none\"",
        "rec.inner.value * 2 + (flag ? 1 : 0)",
        "t.count == 0 ? \"empty\" : t",
        "n / 0 == 0 ? n % 0 : -n",
        "flag && it.online || !flag ? \"\\(phase)\\(tick)\\(s)\\(t)\" : \"x\"",
        "list.count > 2 ? list.last : list.first",
        "upper(it.name ?? \"x\")",
        "count(list) > 2 ? lower(\"\\(s)A\") : str(n)",
        "\"\\(count(items)) of \\(max(n, phase)) \\(fixed(n, 2))\"",
        "l10n(\"Key.\\(phase)\")",
        "join(list, \", \") + \" / \" + padStart(str(tick), 4, \"0\")",
        "(tick * 9223372036854775807 + 1) % (phase - 2) == 0 ? -flag : !n",
        "it.id * 2.5 - (flag ? tick : n) / 3 >= 1 ? it.id % 0 : (t ?? 4) * 2",
        "(flag + 1) * (phase > 2 ? 1.5 : 2) - -tick",
        "rec.inner.value + it.id * (phase % 2 == 0 ? 1 : -1) + (it.missing ?? 0)",
        "\"\\(phase * 3 % 4)/\\(it.id + n) \\(!flag)\"",
        "rec.inner == it.id ? s.count : rec.missing ?? t.count",
        "s.count > 40 && rec.inner != nil ? -s.count : list.count * 2",
        "rec.num + it.id * (rec.flag ? 1 : -1) + (rec.missing ?? 0)",
        "max(0, 1 - n / 3) * (phase + cos(n * 0.5) * 20) - sin(tick)",
        "clamp(n / 4, 0, 1) + clamp(tick, 3, 9) * clamp(n, 5, 2)",
        "floor(n * 1.5) % 3 + ceil(n / 2) - round(n * 0.7) + abs(-n)",
        "sqrt(n - 1) + pow(n, 2) + pow(n / 2, 0.5) + atan2(n, phase - 2) + tan(n)",
        "min(t, n) == n ? max(rec.missing, n) : min(n, rec.missing) + 1",
        "max(flag, n) * 2 + min(it.id, 2.0) + abs(rec.missing)",
        "floor(it.name) == nil ? clamp(t, 1, 3) : max(s, 1)",
        "max(list, 3) == 3 || min(flag, list) == nil",
        "flag ? cos(n) : it.online ? sin(n) : it.tags.count + floor(t)",
    ]

    func values() -> [(slots: [String: Value], item: Value)] {
        let item: (Int) -> Value = { k in
            .record(["id": .int(k), "name": .string("Name \(k)"), "status": .string(k % 2 == 0 ? "online" : "away"), "online": .bool(k % 2 == 0), "tags": .list(k > 1 ? [.string("t\(k)"), .int(k)] : [])])
        }
        var out: [(slots: [String: Value], item: Value)] = []
        for k in 0..<6 {
            out.append((["phase": .int(k), "tick": .int(k * 7 - 3), "n": k == 4 ? .double(2.5) : .int(k), "s": .string(String(repeating: "ab", count: k * 40)), "t": k == 3 ? .null : .string("t\(k)"), "flag": .bool(k % 3 == 0), "rec": .record(["inner": .record(["value": .int(k)]), "num": k == 2 ? .double(1.5) : .int(k * 3), "flag": .bool(k % 2 == 0)]), "list": .list((0..<k).map { .int($0) })], k == 5 ? .string("plain") : item(k)))
        }
        return out
    }

    func testTreesEvaluateLikeTheInterpreterWithTheSameSteps() throws {
        let body = FastTreeTests.expressions.map { "Text(\($0))" }.joined(separator: "\n        ")
        let doc = try LoomCompiler.compile("""
        state phase = 0
        state tick = 0
        state n = 1
        state s = ""
        state t = ""
        state flag = false
        state rec = ["inner": ["value": 1], "num": 0, "flag": false]
        state list = []
        state items = []
        VStack {
            for it, i in items {
                \(body)
            }
        }
        """)
        var trees = 0
        for (k, ex) in doc.exprs.enumerated() {
            guard case .none = ex.fast, let tree = FastTree.build(ex.code) else { continue }
            trees += 1
            for (slots, item) in values() {
                let s = doc.state.map { slots[$0.name] ?? $0.initial }
                let locals: [Value] = [item, .int(k)]
                var a = 0, b = 0
                let x = VM.interpret(ex, s, locals, DefaultEnvironment(strings: ["Key.2": "two"]), doc.exprs, 0, &a, VMStack.current)
                let y = tree.eval(s, locals, DefaultEnvironment(strings: ["Key.2": "two"]), &b)
                XCTAssertEqual(x, y, "expr \(k): \(ex.code)")
                XCTAssertEqual(a, b, "steps of expr \(k): \(ex.code)")
            }
        }
        XCTAssertGreaterThanOrEqual(trees, 15)
    }

    func testNumericTreesKeepNoStateBetweenEvaluations() throws {
        let doc = try LoomCompiler.compile("""
        state a = 0
        state b = 0
        state flag = false
        Text(str(flag ? max(a, b) * cos(a) : a + floor(b)))
        Rect().opacity(flag ? max(a, b) * cos(a) : a + floor(b))
        """)
        let inputs: [[Value]] = [
            [.int(2), .double(3.5), .bool(true)], [.string("4"), .int(1), .bool(true)], [.int(2), .double(3.5), .bool(false)],
            [.null, .int(5), .bool(true)], [.string("x"), .null, .bool(false)], [.double(.nan), .int(5), .bool(true)],
            [.list([.int(1)]), .int(1), .bool(true)], [.int(2), .double(3.5), .bool(true)],
        ]
        var trees = 0
        for ex in doc.exprs {
            guard case .none = ex.fast, let shared = FastTree.build(ex.code) else { continue }
            trees += 1
            for slots in inputs + inputs.reversed() {
                let fresh = try XCTUnwrap(FastTree.build(ex.code))
                var a = 0, b = 0, c = 0
                let expected = VM.interpret(ex, slots, [], nil, doc.exprs, 0, &a, VMStack.current)
                XCTAssertEqual("\(shared.eval(slots, [], nil, &b))", "\(expected)", "\(slots)")
                XCTAssertEqual("\(fresh.eval(slots, [], nil, &c))", "\(expected)", "\(slots)")
                XCTAssertEqual(a, b)
                XCTAssertEqual(a, c)
            }
        }
        XCTAssertGreaterThanOrEqual(trees, 2)
    }

    func testNumericCallsMatchTheInterpreterForEveryArgument() throws {
        let values: [Value] = [.null, .bool(true), .int(0), .int(3), .int(-2), .int(.min), .double(0.5), .double(-1.5), .double(.nan), .double(.infinity), .string("2"), .string("x"), .list([.int(1)])]
        let calls: [(fn: Builtin, count: Int)] = [
            (.abs, 1), (.round, 1), (.floor, 1), (.ceil, 1), (.sin, 1), (.cos, 1), (.tan, 1), (.sqrt, 1),
            (.min, 2), (.max, 2), (.atan2, 2), (.pow, 2), (.clamp, 3),
        ]
        for (fn, count) in calls {
            let slots = (0..<count).map { Instr.slot(Int32($0)) }
            let tree = try XCTUnwrap(FastTree.build(slots + [Instr.call(fn, UInt8(count))]))
            var argumentLists: [[Value]] = [[]]
            for _ in 0..<count { argumentLists = argumentLists.flatMap { list in values.map { list + [$0] } } }
            for arguments in argumentLists {
                var steps = 0
                XCTAssertEqual("\(tree.eval(arguments, [], nil, &steps))", "\(VM.call(fn, arguments, nil))", "\(fn) \(arguments)")
                var last = VM.stepLimit - steps, over = last + 1
                XCTAssertEqual("\(tree.eval(arguments, [], nil, &last))", "\(VM.call(fn, arguments, nil))", "\(fn) \(arguments)")
                XCTAssertEqual(tree.eval(arguments, [], nil, &over), .null, "\(fn) \(arguments)")
            }
        }
    }

    func testScalarShortCircuitsMatchTheInterpreterWithTheSameSteps() throws {
        let values: [Value] = [.null, .bool(false), .bool(true), .int(0), .int(3), .int(.min), .double(0), .double(.nan), .double(1.5)]
        for op in [BinaryOp.and, .or, .coalesce] {
            let ex = Expr(code: [.slot(0), .shortCircuit(op, 3), .slot(1), .slot(2), .binary(.add)])
            let tree = try XCTUnwrap(FastTree.build(ex.code))
            for x in values {
                for y in values {
                    var a = 0, b = 0
                    let expected = VM.interpret(ex, [x, y, .int(1)], [], nil, [ex], 0, &a, VMStack.current)
                    XCTAssertEqual("\(tree.eval([x, y, .int(1)], [], nil, &b))", "\(expected)", "\(op) \(x) \(y)")
                    XCTAssertEqual(a, b, "\(op) \(x) \(y)")
                }
            }
        }
    }

    func testClampPutsTheNumberBetweenItsBounds() throws {
        let tree = try XCTUnwrap(FastTree.build([.slot(0), .slot(1), .slot(2), .call(.clamp, 3)]))
        func clamp(_ value: Double, _ low: Double, _ high: Double) -> Value {
            var steps = 0
            return tree.eval([.double(value), .double(low), .double(high)], [], nil, &steps)
        }
        XCTAssertEqual(clamp(-1, 0, 4), .double(0))
        XCTAssertEqual(clamp(3, 0, 4), .double(3))
        XCTAssertEqual(clamp(9, 0, 4), .double(4))
        XCTAssertEqual(clamp(3, 4, 0), .null)
    }

    func testPairsOfMinAndMaxMatchLongerLists() {
        let values: [Value] = [.null, .bool(true), .bool(false), .int(0), .int(1), .int(-3), .int((1 << 53) + 1), .double(1), .double(-0.0), .double(2.5), .double(.nan), .double(.infinity), .double(9007199254740992), .string("1"), .string("b"), .string(""), .list([.int(1)]), .record(["a": .int(1)])]
        for a in values {
            for b in values {
                for fn in [Builtin.min, .max] {
                    XCTAssertEqual("\(VM.call(fn, [a, b], nil))", "\(VM.call(fn, [a, b, .null], nil))", "\(fn) \(a) \(b)")
                }
            }
        }
    }

    func testTreeStopsAtTheStepLimitLikeTheInterpreter() throws {
        let doc = try LoomCompiler.compile("""
        state s = ""
        Text(s.count + s.count + s.count + s.count > 0 ? "a" : "b")
        Text(s.count > 0 ? "\\(s)\\(s)\\(s)\\(s)" + s : "")
        """)
        var limited = 0
        let big = Value.string(String(repeating: "x", count: 900_000))
        for ex in doc.exprs {
            guard case .none = ex.fast, let tree = FastTree.build(ex.code) else { continue }
            var a = 0, b = 0
            let x = VM.interpret(ex, [big], [], nil, doc.exprs, 0, &a, VMStack.current)
            let y = tree.eval([big], [], nil, &b)
            XCTAssertEqual(x, y)
            XCTAssertEqual(a, b)
            if a > VM.stepLimit { limited += 1 }
        }
        XCTAssertGreaterThanOrEqual(limited, 1)
    }

    func testCallsAndUnknownShapesStayInTheInterpreter() throws {
        let doc = try LoomCompiler.compile("""
        state items = []
        Text(items.map(x => x + 1).count > 0 ? "y" : "n")
        Text("\\(items[0])")
        """)
        var checked = 0
        for ex in doc.exprs where ex.calls || ex.code.contains(where: { if case .index = $0 { return true } else { return false } }) {
            XCTAssertNil(FastTree.build(ex.code))
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 2)
    }

    func testRuntimeUsesTreesAfterWarmUpAndKeepsResults() throws {
        let doc = try LoomCompiler.compile("""
        state phase = 0
        VStack(spacing: 2) {
            for i in range(400) {
                Text("\\((phase + i) % 3 == 0 ? "on" : "off") \\(i)")
            }
        }
        """)
        let rt = LoomRuntime(document: doc)
        for p in 1...12 {
            rt.set("phase", .int(p))
            _ = rt.flush()
            let fresh = LoomRuntime(document: doc, initialState: ["phase": .int(p)])
            var a: [String] = [], b: [String] = []
            rt.root.forEachDescendant { if $0.kind == .text { a.append($0.style.text) } }
            fresh.root.forEachDescendant { if $0.kind == .text { b.append($0.style.text) } }
            XCTAssertEqual(a, b, "phase \(p)")
        }
    }

    func testRowsFollowEveryOuterBindingAfterWarmUp() throws {
        let document = try LoomCompiler.compile("""
        state rows = []
        state first = 0
        state second = 0
        VStack {
            let a = first * 2
            let b = second + 1
            for row in rows key row.id {
                Text(row.title + ":" + str(a))
                Text(str(b) + row.title)
                Text(str(a + b) + str(max(a, b)))
                Text(join(map(range(2), i => str(a + i)), ","))
                Text(row.title).opacity(clamp(b / 50, 0, 1)).offset(x: cos(a) * 4, y: b)
                for tag in row.tags {
                    let c = a + 1
                    Text(tag + str(a))
                    Text(tag + str(b))
                    Text(tag + str(c) + row.title)
                }
            }
            Text(str(a) + str(b))
        }
        """)
        func rows(_ title: String) -> Value {
            .list(["x", "y", "z"].map { .record(["id": .string($0), "title": .string(title + $0), "tags": .list([.string("one"), .string("two")])]) })
        }
        for trust in [LoomTrust.app, LoomTrust.untrusted] {
            var state: [String: Value] = ["rows": rows("A"), "first": .int(0), "second": .int(0)]
            let runtime = LoomRuntime(document: document, initialState: state, trust: trust)
            _ = runtime.flush()
            let changes: [[String: Value]] = [
                ["first": .int(1)], ["first": .int(2)], ["second": .int(5)], ["second": .int(6)], ["first": .int(3), "second": .int(7)],
                ["first": .int(4)], ["rows": rows("B")], ["second": .int(8), "rows": rows("C")], ["first": .int(5)], ["second": .int(9)],
            ]
            for (step, change) in (changes + changes + changes).enumerated() {
                for (name, value) in change {
                    let value = name == "rows" ? value : Value.int((value.asInt ?? 0) + step)
                    state[name] = value
                    runtime.set(name, value)
                }
                _ = runtime.flush()
                let fresh = LoomRuntime(document: document, initialState: state, trust: trust)
                var shown: [Style] = [], expected: [Style] = []
                runtime.root.forEachDescendant { if $0.kind == .text { shown.append($0.storedStyle) } }
                fresh.root.forEachDescendant { if $0.kind == .text { expected.append($0.storedStyle) } }
                XCTAssertEqual(shown.map(\.text), expected.map(\.text), "step \(step)")
                XCTAssertEqual(shown, expected, "step \(step)")
            }
        }
    }

    func testAppExpressionsKeepTheirStepBudgetAfterWarmUp() throws {
        let rt = try loomRuntime("""
        state kind = "none"
        on scan(text) {
            kind = regexMatches(text, "[0-9]+ (USD|EUR|GBP)$") ? "price" : regexMatches(text, "[a-z]+@[a-z]+[.]com$") ? "mail" : "text"
        }
        VStack { Text(kind) }
        """, trust: .app)
        _ = rt.flush()
        let message = Value.string(String(repeating: "Lorem ipsum dolor sit amet. ", count: 90) + "write to someone@example.com")
        for round in 0..<400 {
            rt.handle("scan", [message])
            XCTAssertEqual(rt.value(of: "kind"), .string("mail"), "round \(round)")
            rt.handle("scan", [.string("12 USD")])
            XCTAssertEqual(rt.value(of: "kind"), .string("price"), "round \(round)")
        }
    }

    func testIntegerFastPathMatchesTheGeneralOperators() throws {
        let edge: [Value] = [.null, .bool(false), .bool(true), .double(0), .double(-0.0), .double(0.5), .double(-1.5), .double(.nan), .double(.infinity), .double(-.infinity), .double(9_007_199_254_740_992), .double(9_223_372_036_854_775_808)]
            + [0, 1, -1, 2, 3, -3, 7, -7, Int.max, Int.min, Int.max - 1, Int.min + 1, (1 << 53) + 1, (1 << 53), -(1 << 53) - 1, 1 << 62].map { Value.int($0) }
        let ops: [BinaryOp] = [.add, .sub, .mul, .div, .mod, .eq, .ne, .lt, .le, .gt, .ge, .and, .or, .coalesce]
        for op in ops {
            let tree = try XCTUnwrap(FastTree.build([.slot(0), .slot(1), .binary(op)]))
            for x in edge {
                for y in edge {
                    var steps = 0
                    let expected = "\(VM.mixed(op, x, y))"
                    XCTAssertEqual("\(tree.eval([x, y], [], nil, &steps))", expected, "\(op) \(x) \(y)")
                    XCTAssertEqual("\(VM.binary(op, x, y))", expected, "\(op) \(x) \(y)")
                }
            }
        }
    }
}
