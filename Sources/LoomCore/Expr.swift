import Foundation

public enum UnaryOp: UInt8 { case not, neg }

public enum BinaryOp: UInt8 {
    case add, sub, mul, div, mod, eq, ne, lt, le, gt, ge, and, or, coalesce

    public var shortCircuits: Bool { self == .and || self == .or || self == .coalesce }
}

public enum Builtin: UInt8, CaseIterable {
    case count, str, upper, lower, min, max, abs, round, floor, ceil, fixed, contains, join, l10n, plural, range, first, last, sum, sort, reverse, slice, filterEq, keys, trim, isEmpty, hex, compact, utf16, color, hsl, substring, padStart, padEnd, sin, cos, tan, atan2, pow, sqrt, random
    case unique, zip, chunk, split, replace, startsWith, endsWith, format, clamp, regexMatches
    case sha256, uuid, base64, base64Decode, formatNumber, formatCurrency, formatDate, relativeDate, formatFileSize, formatDuration, l10nPlural
    case jsonParse, jsonEncode, jsonDecode, dateParse, dateFormat, dateDayRange
    case mergeRecord, regexExtract, regexFindAll, parseInt, parseDouble
    case removeAt, indexOf, oklch, oklchToRGB, log
    case darker, lighter, mix
    case dateParts, shortTime, uses12HourClock, datePattern, formatPercent, currencyName, formatUnits
    case mixColors
    case bitAnd, bitOr, bitXor, shiftLeft, shiftRight, wrapMul, hash32
    case splitWhitespace, codepoints, fromCodepoints, emojiStripSkinTone, emojiWithSkinTone, emojiNormalize
    case formatCompactNumber
    case formatDatePattern
    case textRuns

    case capitalize, symbolAvailable, imageSize
    case percentEncode
    case placeDisc
    case luma
    case entries
    case keyLabel

    public var isInternal: Bool { self == .entries }

    private static let names = Dictionary(uniqueKeysWithValues: allCases.filter { !$0.isInternal }.map { (String(describing: $0), $0) })
        .merging([
            "len": .count, "string": .str, "tr": .l10n, "sorted": .sort, "reversed": .reverse, "where": .filterEq, "length": .utf16,
            "colour": .color, "hsla": .hsl, "substr": .substring, "$mergeRecord": .mergeRecord, "$removeAt": .removeAt, "$entries": .entries,
        ]) { $1 }

    public static func named(_ name: String) -> Builtin? { names[name] }
}

public enum EachOp: UInt8, CaseIterable {
    case map, filter, sum, sortBy, any, all, count, find, findIndex, minBy, maxBy, reduce, groupBy

    private static let names = Dictionary(uniqueKeysWithValues: allCases.map { (String(describing: $0), $0) })
        .merging(["len": .count, "first": .find]) { $1 }

    public static func named(_ name: String) -> EachOp? { names[name] }

    public var frame: Int { self == .reduce ? 3 : 2 }
}

public enum Instr: Hashable {
    case push(Value)
    case slot(Int32)
    case local(Int32)
    case field(LoomFieldSite)
    case index
    case unary(UnaryOp)
    case binary(BinaryOp)
    case jump(Int32)
    case jumpIfFalse(Int32)
    case shortCircuit(BinaryOp, Int32)
    case call(Builtin, UInt8)
    case concat(UInt16)
    case makeList(UInt16)
    case makeRecord(LoomRecordLiteral)
    case host(Int32, UInt8)
    case apply(Int32, UInt8)
    case each(EachOp, Int32, UInt8)
    case frame(UInt8)
    case store(UInt8)
    case localField(Int32, LoomFieldSite)
    case localIndex(Int32, Int32)

    public static func field(_ name: String) -> Instr { .field(LoomFieldSite.make(name)) }
    public static func makeRecord(_ keys: [String]) -> Instr { .makeRecord(LoomRecordLiteral(keys)) }

    var popCount: Int {
        switch self {
        case .push, .slot, .local, .localField, .localIndex, .jump, .frame: return 0
        case .field, .unary, .jumpIfFalse, .shortCircuit, .store: return 1
        case .index, .binary: return 2
        case let .call(_, n), let .host(_, n), let .apply(_, n): return Int(n)
        case let .concat(n), let .makeList(n): return Int(n)
        case let .makeRecord(literal): return literal.keys.count
        case let .each(op, _, _): return op == .reduce ? 2 : 1
        }
    }
}

enum Operand: Hashable {
    case constant(Value)
    case slot(Int)
    case slotField(Int, LoomFieldSite)
    case local(Int)
    case localField(Int, LoomFieldSite)

    func isLoopInvariant(before base: Int) -> Bool {
        switch self {
        case .slot, .constant: return true
        case let .local(index): return index < base
        case .slotField, .localField: return false
        }
    }

    init?(_ i: Instr) {
        switch i {
        case let .push(v): self = .constant(v)
        case let .slot(s): self = .slot(Int(s))
        case let .local(l): self = .local(Int(l))
        default: return nil
        }
    }

    @inline(__always)
    func value(_ slots: [Value], _ scope: LocalScope) -> Value {
        var steps = 0
        return scope.withValues { value(slots, $0, &steps) }
    }

    @inline(__always)
    func value(_ slots: [Value], _ locals: ValueBuffer, _ steps: inout Int) -> Value {
        switch self {
        case let .constant(v): return v
        case let .slot(s): return s >= 0 && s < slots.count ? slots[s] : .null
        case let .slotField(s, f):
            guard s >= 0 && s < slots.count else { return .null }
            let base = slots[s]
            if let v = f.read(value: base) { return v }
            return VM.chargedField(base, f, &steps)
        case let .local(l): return locals.at(l) ?? .null
        case let .localField(l, f):
            guard let base = locals.at(l) else { return .null }
            if let v = f.read(value: base) { return v }
            return VM.chargedField(base, f, &steps)
        }
    }
}

enum FastPath: Hashable {
    case none
    case operand(Operand)
    indirect case binary(Operand, Operand, BinaryOp)
}

public struct SlotField: Hashable {
    public let slot: Int
    public let name: String
}

final class ExprFieldDeps: Hashable {
    let whole: SlotSet
    let fields: [SlotField]

    init(whole: SlotSet, fields: [SlotField]) {
        self.whole = whole
        self.fields = fields
    }

    static func == (a: ExprFieldDeps, b: ExprFieldDeps) -> Bool { a === b || (a.whole == b.whole && a.fields == b.fields) }
    func hash(into h: inout Hasher) {
        h.combine(whole)
        h.combine(fields)
    }
}

public struct Expr: Hashable {
    var fast: FastPath = .none
    public var usesLocals: Bool
    public private(set) var calls = false
    public private(set) var compiles = false
    var iterates = false
    private(set) var refinable = false
    private(set) var extendsLocal = false
    private var costlyBits: UInt8 = 0
    public var code: [Instr]
    var exec: [Instr] = []
    private var depSet: SlotSet
    private var fieldInfo: ExprFieldDeps?

    private(set) var costlyHeight: Int? {
        @inline(__always) get { costlyBits & 63 == 0 ? nil : Int(costlyBits & 63) - 1 }
        set { costlyBits = costlyBits & 192 | (newValue.map { UInt8($0 + 1) } ?? 0) }
    }

    private(set) var reachesCostly: Bool {
        @inline(__always) get { costlyBits & 64 != 0 }
        set { costlyBits = costlyBits & 191 | (newValue ? 64 : 0) }
    }

    private(set) var asksHost: Bool {
        get { costlyBits & 128 != 0 }
        set { costlyBits = costlyBits & 127 | (newValue ? 128 : 0) }
    }

    public var deps: SlotSet {
        @inline(__always) get { depSet }
        set {
            let whole = wholeDeps, fields = fieldDeps
            depSet = newValue
            setFieldInfo(whole: whole, fields: fields)
        }
    }

    public var wholeDeps: SlotSet {
        @inline(__always) get { fieldInfo?.whole ?? depSet }
        set { setFieldInfo(whole: newValue, fields: fieldDeps) }
    }

    public var fieldDeps: [SlotField] {
        @inline(__always) get { fieldInfo?.fields ?? [] }
        set { setFieldInfo(whole: wholeDeps, fields: newValue) }
    }

    private mutating func setFieldInfo(whole: SlotSet, fields: [SlotField]) {
        fieldInfo = whole == depSet && fields.isEmpty ? nil : ExprFieldDeps(whole: whole, fields: fields)
    }

    struct Selector: Hashable {
        let slot: Int
        let key: Operand
        let membership: Bool
    }

    private static func selectorFromPrefix(_ code: [Instr], end: Int) -> Selector? {
        guard end >= 3 else { return nil }
        if case let .slot(s) = code[0], case .call(.contains, 2) = code[end - 1] {
            if end == 3 {
                switch code[1] {
                case let .local(l): return Selector(slot: Int(s), key: .local(Int(l)), membership: true)
                case let .localField(l, site): return Selector(slot: Int(s), key: .localField(Int(l), site), membership: true)
                default: return nil
                }
            }
            if end == 4, case let .local(l) = code[1], case let .field(site) = code[2] {
                return Selector(slot: Int(s), key: .localField(Int(l), site), membership: true)
            }
            return nil
        }
        guard case let .binary(op) = code[end - 1], op == .eq || op == .ne else { return nil }
        if case let .slot(s) = code[0] {
            if end == 3 {
                switch code[1] {
                case let .local(l): return Selector(slot: Int(s), key: .local(Int(l)), membership: false)
                case let .localField(l, site): return Selector(slot: Int(s), key: .localField(Int(l), site), membership: false)
                default: return nil
                }
            }
            if end == 4, case let .local(l) = code[1], case let .field(site) = code[2] {
                return Selector(slot: Int(s), key: .localField(Int(l), site), membership: false)
            }
            return nil
        }
        guard case let .slot(s) = code[end - 2] else { return nil }
        if end == 3 {
            switch code[0] {
            case let .local(l): return Selector(slot: Int(s), key: .local(Int(l)), membership: false)
            case let .localField(l, site): return Selector(slot: Int(s), key: .localField(Int(l), site), membership: false)
            default: return nil
            }
        }
        if end == 4, case let .local(l) = code[0], case let .field(site) = code[1] {
            return Selector(slot: Int(s), key: .localField(Int(l), site), membership: false)
        }
        return nil
    }

    var selector: Selector? {
        if case let .binary(a, b, op) = fast, op == .eq || op == .ne {
            switch (a, b) {
            case let (.slot(s), k), let (k, .slot(s)):
                switch k {
                case .local, .localField: return Selector(slot: s, key: k, membership: false)
                default: return nil
                }
            default: return nil
            }
        }
        let end = code.last == .unary(.not) ? code.count - 1 : code.count
        if end == 3 || end == 4, let direct = Self.selectorFromPrefix(code, end: end) {
            return direct
        }
        guard !calls, !iterates, code.count >= 6 else { return nil }
        let condEnd: Int
        if case .jumpIfFalse = code[3] {
            condEnd = 3
        } else if code.count >= 7, case .jumpIfFalse = code[4] {
            condEnd = 4
        } else {
            return nil
        }
        guard let sel = Self.selectorFromPrefix(code, end: condEnd), depSet.isOnly(sel.slot) else { return nil }
        for i in (condEnd + 1)..<code.count {
            if case let .slot(other) = code[i], Int(other) == sel.slot { return nil }
        }
        return sel
    }

    struct Facts {
        fileprivate private(set) var usesLocals = false
        fileprivate private(set) var builds = false
        fileprivate private(set) var iterates = false
        fileprivate private(set) var applies = false
        fileprivate private(set) var deps = SlotSet()
        fileprivate private(set) var whole = SlotSet()
        fileprivate private(set) var fields: [SlotField] = []
        fileprivate private(set) var callers: [(index: Int, end: Int, lowest: Int)] = []
        fileprivate private(set) var edges: [(index: Int32, base: UInt8?)] = []
        fileprivate private(set) var callsLater = false
        fileprivate private(set) var shown: [Int32] = []
        private var openSlot: Int?
        private var lowestLocal = Int.max
        private var expression = 0

        mutating func add(_ instruction: Instr) {
            if case let .field(site) = instruction { return add(field: site.name) }
            finishSlot()
            switch instruction {
            case let .slot(slot): add(slot: slot)
            case let .local(local): add(local: local)
            case let .apply(f, _): add(apply: f)
            case let .each(_, f, base): add(each: f, base)
            case .makeRecord, .makeList, .index: addBuilding()
            default: break
            }
        }

        @inline(__always)
        mutating func finishSlot() {
            guard let slot = openSlot else { return }
            whole.insert(slot)
            openSlot = nil
        }

        mutating func add(slot: Int32) {
            deps.insert(Int(slot))
            openSlot = Int(slot)
        }

        @inline(__always)
        mutating func add(field name: String) {
            if let slot = openSlot { add(slot: slot, field: name) }
        }

        @inline(never)
        private mutating func add(slot: Int, field name: String) {
            let field = SlotField(slot: slot, name: name)
            if !fields.contains(field) { fields.append(field) }
            openSlot = nil
        }

        mutating func add(local: Int32) {
            usesLocals = true
            lowestLocal = Swift.min(lowestLocal, Int(local))
        }

        mutating func add(apply f: Int32) {
            applies = true
            add(call: f, nil)
        }

        mutating func add(each f: Int32, _ base: UInt8) {
            iterates = true
            add(call: f, base)
        }

        private mutating func add(call f: Int32, _ base: UInt8?) {
            edges.append((f, base))
            if Int(f) > expression { callsLater = true }
        }

        mutating func addBuilding() { builds = true }

        mutating func add(shown index: Int32) { shown.append(index) }

        fileprivate mutating func finish(calls: Bool) {
            if calls { callers.append((expression, edges.count, lowestLocal)) }
            expression += 1
            if !deps.isEmpty {
                deps = SlotSet()
                whole = SlotSet()
            }
            if !fields.isEmpty { fields = [] }
            usesLocals = false
            builds = false
            iterates = false
            applies = false
            lowestLocal = Int.max
            openSlot = nil
        }
    }

    func fusing() -> Expr {
        var e = self
        e.exec = Expr.fused(code)
        return e
    }

    static func fused(_ code: [Instr]) -> [Instr] {
        var fusable = false
        var jumps = false
        for n in code.indices {
            switch code[n] {
            case .jump, .jumpIfFalse, .shortCircuit:
                jumps = true
            case .local:
                if n + 1 < code.count, case .field = code[n + 1] { fusable = true }
                else if n + 2 < code.count, case .index = code[n + 2] { fusable = true }
            default:
                break
            }
        }
        guard fusable else { return [] }
        var targets: [Bool] = []
        if jumps {
            targets = [Bool](repeating: false, count: code.count + 1)
            for i in code {
                switch i {
                case let .jump(t), let .jumpIfFalse(t), let .shortCircuit(_, t): if t >= 0 && Int(t) <= code.count { targets[Int(t)] = true }
                default: break
                }
            }
        }
        func isTarget(_ i: Int) -> Bool { jumps && targets[i] }
        var out: [Instr] = []
        out.reserveCapacity(code.count)
        var map: [Int] = jumps ? [Int](repeating: 0, count: code.count + 1) : []
        var i = 0
        var changed = false
        while i < code.count {
            if jumps { map[i] = out.count }
            if case let .local(l) = code[i], i + 1 < code.count, !isTarget(i + 1) {
                if case let .field(f) = code[i + 1] {
                    out.append(.localField(l, f))
                    if jumps { map[i + 1] = out.count - 1 }
                    i += 2
                    changed = true
                    continue
                }
                if i + 2 < code.count, !isTarget(i + 2), case let .push(.int(k)) = code[i + 1], case .index = code[i + 2], k >= 0, k <= Int(Int32.max) {
                    out.append(.localIndex(l, Int32(k)))
                    if jumps {
                        map[i + 1] = out.count - 1
                        map[i + 2] = out.count - 1
                    }
                    i += 3
                    changed = true
                    continue
                }
            }
            out.append(code[i])
            i += 1
        }
        guard changed else { return [] }
        guard jumps else { return out }
        map[code.count] = out.count
        func target(_ t: Int32) -> Int32 { Int32(t >= 0 && Int(t) < map.count ? map[Int(t)] : out.count) }
        for j in out.indices {
            switch out[j] {
            case let .jump(t): out[j] = .jump(target(t))
            case let .jumpIfFalse(t): out[j] = .jumpIfFalse(target(t))
            case let .shortCircuit(op, t): out[j] = .shortCircuit(op, target(t))
            default: break
            }
        }
        return out
    }

    @inline(__always)
    private static func scanCalls(_ code: [Instr], _ visit: (Int32, UInt8?) -> Void) -> Int {
        var lowest = Int.max
        for instruction in code {
            switch instruction {
            case let .local(local): lowest = Swift.min(lowest, Int(local))
            case let .apply(f, _): visit(f, nil)
            case let .each(_, f, base): visit(f, base)
            default: break
            }
        }
        return lowest
    }

    func callees() -> [(index: Int, base: Int?)] {
        var out: [(Int, Int?)] = []
        _ = Expr.scanCalls(code) { index, base in out.append((Int(index), base.map(Int.init))) }
        return out
    }

    public var lowestLocal: Int { Expr.scanCalls(code) { _, _ in } }

    public static func link(_ exprs: inout [Expr], shownBy nodes: [Node] = []) {
        guard exprs.contains(where: \.calls) else { return }
        var facts = Facts()
        for expr in exprs {
            if expr.calls { for instruction in expr.code { facts.add(instruction) } }
            facts.finish(calls: expr.calls)
        }
        for node in nodes {
            for case let .expr(index) in node.props.lazy.map(\.value) { facts.add(shown: index) }
        }
        link(&exprs, facts)
    }

    private static func markReduceBodies(_ exprs: inout [Expr]) {
        var bodies = Set<Int32>()
        for i in exprs.indices where exprs[i].iterates {
            for case let .each(.reduce, f, _) in exprs[i].code where exprs.indices.contains(Int(f)) && bodies.insert(f).inserted {
                exprs[Int(f)].extendsLocal = extendsLocal(exprs[Int(f)].code)
            }
        }
    }

    private static func markCostlyCalls(_ exprs: inout [Expr], _ facts: Facts) {
        let found = CallCosts.findCostly(in: exprs, facts.callers, facts.edges, shown: facts.shown)
        for (i, height, asksHost) in found.costly {
            exprs[i].costlyHeight = height
            exprs[i].asksHost = asksHost
            exprs[i].compiles = true
        }
        for i in found.reaching { exprs[i].reachesCostly = true }
    }

    static func extendsLocal(_ code: [Instr]) -> Bool {
        let end = code.count - 1
        guard end >= 2, case .local = code[0], case .binary(.add) = code[end] else { return false }
        var heights = [Int?](repeating: nil, count: code.count)
        heights[1] = 0
        for pc in 1..<end {
            guard let height = heights[pc] else { return false }
            func reaches(_ target: Int, _ height: Int) -> Bool {
                guard height >= 0, height < VM.stackLimit, target > pc, target <= end, (heights[target] ?? height) == height else { return false }
                heights[target] = height
                return true
            }
            switch code[pc] {
            case let .jump(target):
                guard reaches(Int(target), height) else { return false }
            case let .jumpIfFalse(target):
                guard reaches(Int(target), height - 1), reaches(pc + 1, height - 1) else { return false }
            case let .shortCircuit(_, target):
                guard height > 0, reaches(Int(target), height), reaches(pc + 1, height - 1) else { return false }
            case .frame, .store: return false
            default:
                let taken = code[pc].popCount
                guard height >= taken, reaches(pc + 1, height - taken + 1) else { return false }
            }
        }
        return heights[end] == 1
    }

    func start(before local: Int) -> Expr? {
        guard let join = code.last else { return nil }
        var made: [Int] = [], same = 0
        for (index, instruction) in code.dropLast().enumerated() {
            switch instruction {
            case .push, .slot, .field, .binary, .concat, .call(.str, _): if same == index { same += 1 }
            case let .local(read): if same == index, read < local { same += 1 }
            default: break
            }
            guard made.count >= instruction.popCount else { return nil }
            made.removeLast(instruction.popCount)
            made.append(index)
        }
        guard made.count == join.popCount, let last = made.dropLast().lastIndex(where: { $0 < same }) else { return nil }
        let start = Array(code[...made[last]])
        switch join {
        case .binary(.add): return Expr(code: start)
        case .concat: return Expr(code: start + [.concat(UInt16(last + 1))])
        default: return nil
        }
    }

    static func link(_ exprs: inout [Expr], _ facts: Facts) {
        let callers = facts.callers, edges = facts.edges
        guard !callers.isEmpty else { return }
        defer {
            markReduceBodies(&exprs)
            markCostlyCalls(&exprs, facts)
        }
        var captured: [Int: Int] = [:]
        var visits: [Int] = [], changes: [Int] = []
        if facts.callsLater {
            visits = [Int](repeating: 0, count: callers.count)
            changes = [Int](repeating: 0, count: exprs.count)
        }
        var time = 0
        for pass in 0...VM.callDepthLimit {
            var changed = false
            var start = 0
            for caller in callers.indices {
                let (i, end, direct) = callers[caller]
                let calls = start..<end
                start = end
                if pass > 0, !calls.contains(where: { exprs.indices.contains(Int(edges[$0].index)) && changes[Int(edges[$0].index)] > visits[caller] }) { continue }
                time += 1
                if facts.callsLater { visits[caller] = time }
                var deps = exprs[i].depSet
                var whole = exprs[i].wholeDeps
                var fields = exprs[i].fieldDeps
                let previous = pass == 0 ? direct : captured[i] ?? direct
                var lowest = previous
                var refinable = exprs[i].refinable
                for call in calls {
                    let (index, base) = edges[call], f = Int(index)
                    guard exprs.indices.contains(f) else { continue }
                    deps.formUnion(exprs[f].depSet)
                    if let info = exprs[f].fieldInfo {
                        whole.formUnion(info.whole)
                        for field in info.fields where !fields.contains(field) { fields.append(field) }
                    } else {
                        whole.formUnion(exprs[f].depSet)
                    }
                    if let base {
                        let local = captured[f] ?? exprs[f].lowestLocal
                        if local < Int(base) { lowest = Swift.min(lowest, local) }
                    }
                    if exprs[f].refinable { refinable = true }
                }
                let widened = exprs[i].widen(deps, whole, fields, refinable)
                if lowest != previous { captured[i] = lowest }
                if widened || lowest != previous {
                    if facts.callsLater { changes[i] = time }
                    changed = true
                }
                if lowest != Int.max && !exprs[i].usesLocals { exprs[i].usesLocals = true }
            }
            if !changed || !facts.callsLater { break }
        }
    }

    private mutating func widen(_ deps: SlotSet, _ whole: SlotSet, _ fields: [SlotField], _ refinable: Bool) -> Bool {
        guard deps != depSet || refinable != self.refinable || fields.count != (fieldInfo?.fields.count ?? 0) || whole != wholeDeps else { return false }
        depSet = deps
        setFieldInfo(whole: whole, fields: fields)
        self.refinable = refinable
        return true
    }

    static func operand(_ code: [Instr], _ i: inout Int, _ end: Int) -> Operand? {
        guard i < end else { return nil }
        if case let .local(l) = code[i], i + 1 < end, case let .field(f) = code[i + 1] {
            i += 2
            return .localField(Int(l), f)
        }
        if case let .slot(s) = code[i], i + 1 < end, case let .field(f) = code[i + 1] {
            i += 2
            return .slotField(Int(s), f)
        }
        guard let o = Operand(code[i]) else { return nil }
        i += 1
        return o
    }

    static func fastPath(_ code: [Instr]) -> FastPath {
        guard code.count <= 5 else { return .none }
        var i = 0
        if let o = operand(code, &i, code.count), i == code.count { return .operand(o) }
        guard case let .binary(op)? = code.last else { return .none }
        let end = code.count - 1
        i = 0
        guard let a = operand(code, &i, end), let b = operand(code, &i, end), i == end else { return .none }
        return .binary(a, b, op)
    }
}

extension Expr {
    public init(code: [Instr]) {
        var facts = Facts()
        for instruction in code { facts.add(instruction) }
        self = Expr.make(code, &facts)
    }

    static func make(_ code: [Instr], _ facts: inout Facts) -> Expr {
        facts.finishSlot()
        let calls = facts.applies || facts.iterates
        let fieldInfo = facts.fields.isEmpty && facts.whole == facts.deps ? nil : ExprFieldDeps(whole: facts.whole, fields: facts.fields)
        let deps = facts.deps, usesLocals = facts.usesLocals, iterates = facts.iterates
        let compiles = calls || (facts.builds && code.count >= 6), refinable = facts.applies && !facts.whole.isEmpty
        facts.finish(calls: calls)
        return Expr(fast: fastPath(code), usesLocals: usesLocals, calls: calls, compiles: compiles, iterates: iterates, refinable: refinable, code: code, depSet: deps, fieldInfo: fieldInfo)
    }
}

package protocol LoomSeedObserver: AnyObject {
    func seed(_ value: Int)
}

public protocol LoomEnvironment: AnyObject {
    var loomLocale: Locale { get }
    var loomTimeZone: TimeZone { get }
    func localized(_ key: String) -> String
    func formatted(_ key: String, _ args: [Value]) -> String?
    func host(_ index: Int32, _ args: [Value]) -> Value
    func imageSize(_ name: String) -> CGSize?
    func drawsSymbol(_ name: String) -> Bool?
}

public enum LoomEnvironmentDefaults {
    struct Overrides {
        let locale: Locale?
        let timeZone: TimeZone?

        init(_ environment: [String: String] = ProcessInfo.processInfo.environment) {
            func value(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : $0 } }
            locale = value("LOOM_LOCALE").map(Locale.init(identifier:))
            timeZone = value("LOOM_TIMEZONE").flatMap(TimeZone.init(identifier:))
        }
    }

    static var overrides = Overrides()

    public static var locale: Locale { overrides.locale ?? SystemLocale.dates }
    static var numberLocale: Locale { overrides.locale ?? SystemLocale.numbers }
    public static var timeZone: TimeZone { overrides.timeZone ?? .current }
}

extension LoomEnvironment {
    public var loomLocale: Locale { LoomEnvironmentDefaults.locale }
    public var loomTimeZone: TimeZone { LoomEnvironmentDefaults.timeZone }
    public func formatted(_ key: String, _ args: [Value]) -> String? { nil }
    public func host(_ index: Int32, _ args: [Value]) -> Value { .null }
    public func imageSize(_ name: String) -> CGSize? { nil }
    public func drawsSymbol(_ name: String) -> Bool? { nil }
}

public final class DefaultEnvironment: LoomEnvironment {
    public var strings: [String: String]
    public init(strings: [String: String] = [:]) { self.strings = strings }
    public func localized(_ key: String) -> String { strings[key] ?? key }
}

enum ListMembership {
    case inactive
    case first
    #if compiler(>=6.4)
    case seen([Value], Int)
    case indexed([Value], Set<Value>)

    private static func key(_ value: Value) -> Value? {
        switch value {
        case .int: return value
        case let .double(number) where number.isFinite:
            if let integer = Int(exactly: number) { return .int(integer) }
            return value
        case let .string(text) where text.utf8.count <= 128: return value
        default: return nil
        }
    }

    mutating func lookup(_ collection: Value, _ needle: Value, site: Int) -> Value? {
        if case .inactive = self { return nil }
        guard case let .list(items) = collection, (32...512).contains(items.count),
              let target = Self.key(needle) else { return nil }
        switch self {
        case .inactive: return nil
        case .first:
            self = .seen(items, site)
            return nil
        case let .seen(original, firstSite):
            guard firstSite == site, items.isTriviallyIdentical(to: original) else {
                self = .inactive
                return nil
            }
            var keys = Set<Value>()
            keys.reserveCapacity(items.count)
            for item in items {
                guard let key = Self.key(item) else { self = .inactive; return nil }
                keys.insert(key)
            }
            self = .indexed(items, keys)
            return .bool(keys.contains(target))
        case let .indexed(original, keys):
            guard items.isTriviallyIdentical(to: original) else { self = .inactive; return nil }
            return .bool(keys.contains(target))
        }
    }
    #else
    func lookup(_ collection: Value, _ needle: Value, site: Int) -> Value? { nil }
    #endif
}

public enum VM {
    public static let stackLimit = 256
    public static let stepLimit = 100_000
    public static let collectionLimit = 100_000
    public static let callDepthLimit = 32
    public static let tailDepthLimit = 96
    static let tailDepthUnit = 128
    public static let stringLimit = 1 << 20

    public static func eval(_ expr: Expr, slots: [Value], locals: [Value], env: LoomEnvironment?, program: [Expr] = []) -> Value {
        var steps = 0
        return run(expr, slots, ValueBuffer(locals), env, program, 0, &steps)
    }

    static func cost(_ v: Value) -> Int {
        switch v {
        case let .list(l): return l.count
        case let .record(r): return r.count
        case let .spans(s): return s.count
        case let .string(s): return s.utf8.count >> 5
        default: return 0
        }
    }

    static func size(_ v: Value) -> Int {
        switch v {
        case let .string(s): return s.utf8.count >> 5
        case let .list(l): return l.count >> 4
        case let .record(r): return r.count >> 4
        case let .spans(s): return s.count >> 4
        default: return 0
        }
    }

    @inline(__always)
    static func decides(_ op: BinaryOp, _ left: Value) -> Bool {
        switch op {
        case .and: return !left.isTruthy
        case .or: return left.isTruthy
        case .coalesce: return !left.isNull
        default: return false
        }
    }

    @inline(__always)
    static func binaryCost(_ op: BinaryOp, _ a: Value, _ b: Value) -> Int {
        switch op {
        case .and, .or, .coalesce, .sub, .mul, .div, .mod: return 0
        case .add:
            if case .string = a { return 0 }
            if case .string = b { return 0 }
            return size(a) + size(b)
        default: return size(a) + size(b)
        }
    }

    @inline(never)
    static func chargedField(_ base: Value, _ site: LoomFieldSite, _ steps: inout Int) -> Value {
        if case let .string(s) = base { steps += s.utf8.count >> 5 }
        return field(base, site.name)
    }

    static func cost(_ fn: Builtin, _ args: ValueBuffer) -> Int {
        switch fn {
        case .dateParse, .dateFormat, .dateDayRange:
            return 256
        case .first, .last, .isEmpty, .abs, .round, .floor, .ceil, .fixed, .hex, .compact:
            return 0
        case .regexMatches, .regexExtract, .regexFindAll:
            guard args.count >= 2, let text = args[0].asString, let pattern = args[1].asString else { return 0 }
            return LoomRegex.evaluationCost(inputBytes: text.utf8.count, pattern: pattern)
        case .count:
            if case let .string(s)? = args.first { return s.utf8.count >> 5 }
            return 0
        case .range:
            let lo = args.count > 1 ? (args[0].asInt ?? 0) : 0
            let hi = args.count > 1 ? (args[1].asInt ?? 0) : (args.first?.asInt ?? 0)
            guard hi > lo else { return 0 }
            let (length, overflow) = hi.subtractingReportingOverflow(lo)
            return (overflow ? collectionLimit : Swift.min(length, collectionLimit)) >> 4
        case .entries:
            if case let .record(r)? = args.first { return r.count }
            return 0
        case .sort, .keys:
            let n = args.first.map { size($0) } ?? 0
            return n * Swift.max(1, Int.bitWidth - (n << 4).leadingZeroBitCount)
        default:
            var total = 0
            for a in args { total += size(a) }
            return total
        }
    }

    static func string(_ s: String) -> Value {
        s.utf8.count <= stringLimit ? .string(s) : .null
    }

    static func admitted(_ v: Value) -> Value {
        LoomRuntimeLimits.admits(v) ? v : .null
    }

    public static func eval(_ expr: Expr, slots: [Value], locals: [Value], env: LoomEnvironment?, program: [Expr] = [], work: inout Int) -> Value {
        var steps = 0
        defer { work += steps }
        return run(expr, slots, ValueBuffer(locals), env, program, 0, &steps)
    }

    package static func fold(_ expr: Expr, program: [Expr], work: inout Int, stack owner: VMStack) -> Value {
        var stack = owner.take()
        defer { owner.give(&stack) }
        return eval(expr, slots: [], locals: .empty, env: nil, program: program, work: &work, stack: &stack)
    }

    static func eval(_ expr: Expr, slots: [Value], locals: ValueBuffer, env: LoomEnvironment?, program: [Expr] = [], work: inout Int) -> Value {
        var steps = 0
        defer { work += steps }
        return run(expr, slots, locals, env, program, 0, &steps)
    }

    static func eval(_ expr: Expr, slots: [Value], locals: ValueBuffer, env: LoomEnvironment?, program: [Expr], work: inout Int, allowance: Int) -> Value {
        let start = stepLimit - Swift.max(stepLimit, allowance)
        var steps = start
        defer { work += steps - start }
        return run(expr, slots, locals, env, program, 0, &steps)
    }

    static func eval(_ expr: Expr, slots: [Value], locals: ValueBuffer, env: LoomEnvironment?, program: [Expr], work: inout Int, allowance: Int = stepLimit, stack: inout VMValues) -> Value {
        let start = stepLimit - Swift.max(stepLimit, allowance)
        var steps = start
        defer { work += steps - start }
        let value = run(expr, slots, VMLocals(locals), env, program, 0, &steps, &stack)
        guard steps > stepLimit, stack.calls != nil else { return value }
        stack.calls = nil
        steps = start
        return run(expr, slots, VMLocals(locals), env, program, 0, &steps, &stack)
    }

    static func run(_ expr: Expr, _ slots: [Value], _ locals: ValueBuffer, _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ steps: inout Int) -> Value {
        switch expr.fast {
        case let .operand(o):
            steps += 1
            return o.value(slots, locals, &steps)
        case let .binary(a, b, op):
            steps += 1
            let x = a.value(slots, locals, &steps), y = b.value(slots, locals, &steps)
            steps += binaryCost(op, x, y)
            return binary(op, x, y)
        case .none: break
        }
        let owner = VMStack.current
        var stack = owner.take()
        defer { owner.give(&stack) }
        return interpret(expr, from: 0, slots, VMLocals(locals), env, program, depth, &steps, &stack)
    }

    @inline(__always)
    static func operand(_ o: Operand, _ slots: [Value], _ locals: VMLocals, _ stack: VMValues, _ steps: inout Int) -> Value {
        switch o {
        case let .constant(v): return v
        case let .slot(s): return s >= 0 && s < slots.count ? slots[s] : .null
        case let .slotField(s, f):
            guard s >= 0 && s < slots.count else { return .null }
            let base = slots[s]
            if let v = f.read(value: base) { return v }
            return VM.chargedField(base, f, &steps)
        case let .local(l): return locals.at(l, stack) ?? .null
        case let .localField(l, f):
            guard let base = locals.at(l, stack) else { return .null }
            if let v = f.read(value: base) { return v }
            return VM.chargedField(base, f, &steps)
        }
    }

    static func run(_ expr: Expr, _ slots: [Value], _ locals: VMLocals, _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ steps: inout Int, _ stack: inout VMValues) -> Value {
        switch expr.fast {
        case let .operand(o):
            steps += 1
            return operand(o, slots, locals, stack, &steps)
        case let .binary(a, b, op):
            steps += 1
            let x = operand(a, slots, locals, stack, &steps), y = operand(b, slots, locals, stack, &steps)
            steps += binaryCost(op, x, y)
            return binary(op, x, y)
        case .none: break
        }
        return interpret(expr, from: 0, slots, locals, env, program, depth, &steps, &stack)
    }

    static func reachesDepthLimit(_ depth: Int, _ height: Int) -> Bool {
        depth % tailDepthUnit + height > callDepthLimit || depth / tailDepthUnit + height > tailDepthLimit
    }

    @inline(__always)
    static func enter(_ callee: Expr, _ n: Int, _ slots: [Value], _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ steps: inout Int, _ stack: inout VMValues) -> Value {
        let base = stack.count - n
        guard case let .frame(s)? = callee.code.first else {
            return run(callee, slots, VMLocals(frame: base, size: n), env, program, depth, &steps, &stack)
        }
        let size = Swift.max(n, Int(s))
        stack.appendNulls(size - n)
        return interpret(callee, from: 1, slots, VMLocals(frame: base, size: size), env, program, depth, &steps, &stack)
    }

    static func enter(_ callee: Expr, _ given: ContiguousArray<Value>, _ slots: [Value], _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ calls: CallMemory, _ steps: inout Int) -> Value {
        let owner = VMStack.current
        var stack = owner.take()
        let base = stack.count
        for value in given { stack.append(value) }
        stack.calls = calls
        let r = enter(callee, given.count, slots, env, program, depth, &steps, &stack)
        stack.calls = nil
        stack.trim(to: base)
        owner.give(&stack)
        return r
    }

    @inline(__always)
    static func pop(_ stack: inout VMValues, _ base: Int) -> Value {
        stack.count > base ? stack.removeLast() : .null
    }

    static func interpret(_ expr: Expr, _ slots: [Value], _ locals: [Value], _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ steps: inout Int, _ owner: VMStack) -> Value {
        interpret(expr, slots, ValueBuffer(locals), env, program, depth, &steps, owner)
    }

    static func interpret(_ expr: Expr, _ slots: [Value], _ locals: ValueBuffer, _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ steps: inout Int, _ owner: VMStack) -> Value {
        var stack = owner.take()
        defer { owner.give(&stack) }
        return interpret(expr, from: 0, slots, VMLocals(locals), env, program, depth, &steps, &stack)
    }

    static func interpret(_ expr: Expr, from start: Int, to limit: Int = .max, _ slots: [Value], _ entryLocals: VMLocals, _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ steps: inout Int, _ stack: inout VMValues) -> Value {
        let entry = stack.count
        var bottom = entry
        defer { stack.trim(to: entry) }
        var locals = entryLocals
        var pc = start
        let code = expr.exec.isEmpty ? expr.code : expr.exec
        let end = Swift.min(limit, code.count)
        while pc >= 0 && pc < end {
            steps += 1
            if steps > stepLimit || stack.count - bottom > stackLimit {
                stack.probe?.fault(steps > stepLimit ? .instructionLimit : .stackLimit, stack)
                return .null
            }
            switch code[pc] {
            case let .push(v):
                stack.append(v)
            case let .slot(s):
                stack.append(s >= 0 && Int(s) < slots.count ? slots[Int(s)] : .null)
            case let .local(l):
                stack.append(locals.at(Int(l), stack) ?? .null)
            case let .localField(l, site):
                steps += 1
                if let base = locals.at(Int(l), stack) {
                    if let v = site.read(value: base) {
                        stack.append(v)
                    } else {
                        stack.append(chargedField(base, site, &steps))
                    }
                } else {
                    stack.append(.null)
                }
            case let .localIndex(l, k):
                steps += 2
                if let base = locals.at(Int(l), stack) {
                    if let v = base.listElement(Int(k)) {
                        stack.append(v)
                    } else {
                        if case let .string(s) = base { steps += s.utf8.count >> 5 }
                        stack.append(subscriptValue(base, .int(Int(k))))
                    }
                } else {
                    stack.append(.null)
                }
            case let .field(site):
                let base = pop(&stack, bottom)
                if case let .record(r) = base {
                    stack.append(site.read(r))
                } else {
                    if case let .string(s) = base { steps += s.utf8.count >> 5 }
                    stack.append(field(base, site.name))
                }
            case .index:
                let i = pop(&stack, bottom)
                let base = pop(&stack, bottom)
                if case let .string(s) = base { steps += s.utf8.count >> 5 }
                stack.append(subscriptValue(base, i))
            case let .unary(op):
                let v = pop(&stack, bottom)
                switch op {
                case .not: stack.append(.bool(!v.isTruthy))
                case .neg:
                    if case let .int(i) = v, i != .min { stack.append(.int(0 &- i)) } else { stack.append(.double(-(v.asDouble ?? 0))) }
                }
            case let .binary(op):
                let b = pop(&stack, bottom)
                let a = pop(&stack, bottom)
                steps += binaryCost(op, a, b)
                stack.append(binary(op, a, b))
            case let .jump(t):
                pc = Int(t)
                continue
            case let .jumpIfFalse(t):
                let v = pop(&stack, bottom)
                if !v.isTruthy { pc = Int(t); continue }
            case let .shortCircuit(op, t):
                let v = pop(&stack, bottom)
                if decides(op, v) {
                    stack.append(v)
                    pc = Int(t)
                    continue
                }
            case let .call(fn, argc):
                let n = min(Int(argc), stack.count - bottom)
                if n == 1, fn == .lower, pc + 2 < end,
                   case let .string(text) = stack[stack.count - 1], text.utf8.count <= stringLimit,
                   case let .call(nextFn, 2) = code[pc + 2], nextFn == .contains || nextFn == .indexOf {
                    let part: Value?
                    switch code[pc + 1] {
                    case let .local(l): part = locals.at(Int(l), stack) ?? .null
                    case let .slot(s): part = s >= 0 && Int(s) < slots.count ? slots[Int(s)] : .null
                    case let .push(v): part = v
                    default: part = nil
                    }
                    if let part, case let .string(needle) = part {
                        _ = stack.removeLast()
                        steps += 2 + (text.utf8.count >> 5) + (text.utf8.count >> 5) + (needle.utf8.count >> 5)
                        if steps > stepLimit {
                            stack.append(.null)
                        } else if nextFn == .contains {
                            stack.append(.bool(LoomText.containsLower(text, needle)))
                        } else if needle.utf8.count <= stringLimit {
                            let idx: Int
                            if let cached = stack.lastIndexOfLower,
                               LoomText.identical(cached.text, text),
                               LoomText.identical(cached.needle, needle) {
                                idx = cached.index
                            } else {
                                idx = LoomText.indexOfLower(text, needle)
                                stack.lastIndexOfLower = (text, needle, idx)
                            }
                            stack.append(.int(idx))
                        } else {
                            stack.append(.null)
                        }
                        pc += 2
                        break
                    }
                }
                if n == 1, fn == .lower || fn == .upper {
                    let value = stack.removeLast()
                    steps += size(value)
                    stack.append(steps > stepLimit ? .null : LoomText.changeCase(fn, value))
                    break
                }
                if n == 2, fn == .contains, case let .string(text) = stack[stack.count - 2] {
                    let part = stack.removeLast()
                    _ = stack.removeLast()
                    steps += (text.utf8.count >> 5) + size(part)
                    stack.append(steps > stepLimit ? .null : .bool(LoomText.contains(text, part.text)))
                    break
                }
                let r: Value
                do {
                    let args = stack.top(n)
                    steps += cost(fn, args)
                    if steps > stepLimit {
                        r = .null
                    } else if fn == .contains, n == 2, let result = stack.membership.lookup(args[0], args[1], site: pc) {
                        r = result
                    } else {
                        r = call(fn, args, env)
                    }
                }
                stack.removeLast(n)
                stack.append(r)
            case let .host(index, argc):
                let n = min(Int(argc), stack.count - bottom)
                let args = stack.popArray(n)
                stack.append(env?.host(index, args) ?? .null)
            case let .apply(f, argc):
                let n = min(Int(argc), stack.count - bottom)
                let tail = pc == code.count - 1
                guard (tail ? depth / tailDepthUnit < tailDepthLimit : depth % tailDepthUnit < callDepthLimit), f >= 0, Int(f) < program.count else {
                    stack.probe?.fault(.callDepth, stack, callee: f, base: stack.count - n, count: n)
                    stack.removeLast(n)
                    stack.append(.null)
                    break
                }
                let callee = program[Int(f)]
                let base = stack.count - n
                let next = depth + (tail ? tailDepthUnit : 1)
                let r: Value
                if let height = callee.costlyHeight, let calls = stack.calls, calls.seeks(f) {
                    r = calls.value(f, depth: next, height: height, ContiguousArray(stack.suffix(n)), slots, program, &steps, compile: false, seeks: true) {
                        enter(callee, n, slots, env, program, next, &$0, &stack)
                    }
                } else {
                    stack.probe?.enter(f, base: base, count: n)
                    r = enter(callee, n, slots, env, program, next, &steps, &stack)
                    stack.probe?.leave()
                }
                stack.trim(to: base)
                steps += 1 + cost(r)
                if steps > stepLimit { return .null }
                stack.append(r)
            case let .each(op, f, frameBase):
                let initial = op == .reduce ? (pop(&stack, bottom)) : .null
                let source = pop(&stack, bottom)
                guard depth % tailDepthUnit < callDepthLimit, f >= 0, Int(f) < program.count else {
                    stack.probe?.fault(.callDepth, stack, callee: f)
                    stack.append(.null)
                    break
                }
                stack.probe?.enter(f, base: -1, count: 0)
                let rows = op == .sortBy ? source.asList : nil
                let body = program[Int(f)]
                let r: Value?
                if op == .map || rows != nil, case let .list(items) = source,
                   case let .operand(.localField(index, site)) = body.fast, index == Int(frameBase) {
                    r = mappedFields(items, site, &steps)
                } else {
                    r = each(rows == nil ? op : .map, source, initial, body, Int(frameBase), slots, locals, env, program, depth, &steps, &stack)
                }
                stack.probe?.leave()
                guard let r else { return .null }
                if let rows, case let .list(keys) = r {
                    stack.append(sortedItems(rows, by: keys))
                } else {
                    stack.append(r)
                }
            case let .frame(size):
                let count = locals.count
                if locals.isFrame && count >= Int(size) { break }
                let base = stack.count
                var i = 0
                while i < count {
                    stack.append(locals.at(i, stack) ?? .null)
                    i += 1
                }
                stack.appendNulls(Int(size) - count)
                locals = VMLocals(frame: base, size: stack.count - base)
                bottom = stack.count
            case let .store(index):
                let v = pop(&stack, bottom)
                if locals.isFrame && Int(index) < locals.size {
                    stack.set(locals.base + Int(index), v)
                }
            case let .concat(n):
                let n = min(Int(n), stack.count - bottom)
                var s = ""
                var fits = true
                for v in stack.suffix(n) where fits {
                    let t = v.text
                    fits = s.utf8.count + t.utf8.count <= stringLimit
                    if fits { s += t }
                }
                stack.removeLast(n)
                steps += s.utf8.count >> 5
                stack.append(fits ? .string(s) : .null)
            case let .makeRecord(literal):
                let made: Value
                if literal.keys.count <= stack.count - bottom {
                    made = .record(literal.make(stack.popArray(literal.keys.count), from: 0))
                } else {
                    let n = stack.count - bottom
                    var r: [String: Value] = [:]
                    for (k, v) in zip(literal.keys.suffix(n), stack.suffix(n)) { r[k] = v }
                    stack.removeLast(n)
                    made = .record(r)
                }
                let nodes = LoomRuntimeLimits.consumed(made)
                steps += nodes >> 4
                stack.append(nodes <= LoomRuntimeLimits.valueNodes ? made : .null)
            case let .makeList(n):
                let n = min(Int(n), stack.count - bottom)
                let l = stack.popArray(n)
                let made = Value.list(l)
                let nodes = LoomRuntimeLimits.consumed(made)
                steps += nodes >> 4
                stack.append(nodes <= LoomRuntimeLimits.valueNodes ? made : .null)
            }
            pc += 1
        }
        steps += code.count - end
        return stack.count > bottom ? stack[stack.count - 1] : .null
    }

    static func sortedItems(_ items: [Value], by keys: [Value]) -> Value {
        if case .int = keys.first, case .int = keys.last {
            var ranks: [(Int, Int)] = []
            ranks.reserveCapacity(keys.count)
            for (i, key) in keys.enumerated() {
                guard case let .int(rank) = key else { break }
                ranks.append((rank, i))
            }
            if ranks.count == keys.count {
                ranks.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
                return .list(ranks.map { items[$0.1] })
            }
        }
        let order = LoomSortKeys.order(of: keys) ?? keys.indices.sorted { precedes(keys[$0], keys[$1], earlier: $0 < $1) }
        return .list(order.map { items[$0] })
    }

    private enum EachItems {
        case list([Value])
        case record(LoomRecord)

        var count: Int {
            switch self {
            case let .list(values): return values.count
            case let .record(entries): return entries.count
            }
        }

        subscript(index: Int) -> Value {
            switch self {
            case let .list(values): return values[index]
            case let .record(entries): return VM.entryShape.make(.string(entries.shape.keys[index]), entries.values[index])
            }
        }
    }

    private static func mappedFields(_ items: [Value], _ site: LoomFieldSite, _ steps: inout Int) -> Value? {
        var result: [Value] = []
        result.reserveCapacity(Swift.min(items.count, VMValues.retainedCapacity))
        for item in items {
            let value = site.read(value: item) ?? chargedField(item, site, &steps)
            steps += 2 + cost(value)
            guard steps <= stepLimit else { return nil }
            result.append(value)
        }
        return .list(result)
    }

    static func each(_ op: EachOp, _ source: Value, _ initial: Value, _ body: Expr, _ base: Int, _ slots: [Value], _ locals: VMLocals, _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ steps: inout Int, _ stack: inout VMValues) -> Value? {
        let items: EachItems
        switch source {
        case let .list(values): items = .list(values)
        case let .record(entries) where op == .sortBy:
            items = .list(entries.map { VM.entryShape.make(.string($0.key), $0.value) })
        case let .record(entries): items = .record(entries)
        default: items = .list([])
        }
        let frame = stack.count
        let outerMembership = stack.membership
        stack.membership = items.count >= 32 ? .first : .inactive
        defer {
            stack.membership = outerMembership
            stack.trim(to: frame)
        }
        let kept = Swift.min(base, locals.count)
        var j = 0
        while j < kept {
            stack.append(locals.at(j, stack) ?? .null)
            j += 1
        }
        stack.appendNulls(base - kept)
        let x = frame + base + (op == .reduce ? 1 : 0)
        if op == .reduce { stack.append(initial) }
        stack.append(.null)
        stack.append(.null)
        let view = VMLocals(frame: frame, size: stack.count - frame)
        if op == .reduce, body.extendsLocal, stack.probe == nil, case .local(Int32(base))? = body.code.first {
            return extended(items, x, body, slots, view, env, program, depth, &steps, &stack)
        }
        var out: [Value] = []
        var acc: Value = op == .sum ? .int(0) : .null
        var best: Value = .null
        var hits = 0
        var keyed: [(Value, Int)] = []
        var grouped: [String: [Value]] = [:]
        let itemLocal = x - frame
        var itemField: LoomFieldSite?
        var operation: BinaryOp?
        var right = Value.null
        switch body.fast {
        case let .operand(.localField(local, site)) where local == itemLocal:
            itemField = site
        case let .binary(.localField(local, site), other, op) where local == itemLocal && other.isLoopInvariant(before: base):
            itemField = site
            operation = op
            right = operand(other, slots, view, stack, &steps)
        case let .binary(.local(local), other, op) where local == itemLocal && other.isLoopInvariant(before: base):
            operation = op
            right = operand(other, slots, view, stack, &steps)
        default: break
        }
        for i in 0..<items.count {
            let item = items[i]
            let r: Value
            if let itemField {
                steps += 1
                let field = itemField.read(value: item) ?? chargedField(item, itemField, &steps)
                if let operation {
                    steps += binaryCost(operation, field, right)
                    r = binary(operation, field, right)
                } else {
                    r = field
                }
            } else if let operation {
                steps += 1 + binaryCost(operation, item, right)
                r = binary(operation, item, right)
            } else {
                stack.set(x, item)
                stack.set(x + 1, .int(i))
                r = run(body, slots, view, env, program, depth + 1, &steps, &stack)
            }
            steps += 1 + cost(r)
            if steps > stepLimit { return nil }
            switch op {
            case .map: out.append(r)
            case .filter: if r.isTruthy { out.append(item) }
            case .sum: acc = binary(.add, acc, r)
            case .sortBy: keyed.append((r, i))
            case .any: if r.isTruthy { return .bool(true) }
            case .all: if !r.isTruthy { return .bool(false) }
            case .count: if r.isTruthy { hits += 1 }
            case .find: if r.isTruthy { return item }
            case .findIndex: if r.isTruthy { return .int(i) }
            case .minBy, .maxBy:
                if r != .null, best == .null || (compare(r, best).map { op == .minBy ? $0 < 0 : $0 > 0 } ?? false) {
                    best = r
                    acc = item
                }
            case .reduce: stack.set(x - 1, r)
            case .groupBy:
                steps += cost(item)
                guard steps <= stepLimit else { return nil }
                guard !r.isCollection, !r.isNull else { return .null }
                grouped[r.text, default: []].append(item)
            }
        }
        switch op {
        case .map, .filter: return .list(out)
        case .sum, .minBy, .maxBy: return acc
        case .sortBy:
            keyed.sort { a, b in precedes(a.0, b.0, earlier: a.1 < b.1) }
            return .list(keyed.map { items[$0.1] })
        case .any: return .bool(false)
        case .all: return .bool(true)
        case .count: return .int(hits)
        case .find: return .null
        case .findIndex: return .int(-1)
        case .reduce: return stack.at(x - 1) ?? .null
        case .groupBy: return admitted(.record(grouped.mapValues(Value.list)))
        }
    }

    private static func extended(_ items: EachItems, _ item: Int, _ body: Expr, _ slots: [Value], _ locals: VMLocals, _ env: LoomEnvironment?, _ program: [Expr], _ depth: Int, _ steps: inout Int, _ stack: inout VMValues) -> Value? {
        let end = (body.exec.isEmpty ? body.code : body.exec).count - 1
        var nodes = 0
        for i in 0..<items.count {
            stack.set(item, items[i])
            stack.set(item + 1, .int(i))
            steps += 1
            let added: Value
            if case let .binary(_, right, _) = body.fast {
                added = operand(right, slots, locals, stack, &steps)
            } else {
                added = steps > stepLimit ? .null : interpret(body, from: 1, to: end, slots, locals, env, program, depth + 1, &steps, &stack)
                if steps > stepLimit {
                    steps += 1
                    return nil
                }
            }
            steps += 1
            stack.extend(item - 1, by: added, &nodes, &steps)
            if steps > stepLimit { return nil }
        }
        return stack.at(item - 1) ?? .null
    }

    static func extend(_ value: inout Value, by added: Value, _ nodes: inout Int, _ steps: inout Int) {
        steps += binaryCost(.add, value, added)
        if !appends(added, to: &value, &nodes) {
            value = binary(.add, value, added)
            nodes = 0
        }
        steps += cost(value)
    }

    private static func appends(_ added: Value, to value: inout Value, _ nodes: inout Int) -> Bool {
        guard case let .list(more) = added, case var .list(items) = value, items.count + more.count <= collectionLimit else { return false }
        if !(1...LoomRuntimeLimits.valueNodes).contains(nodes) { nodes = LoomRuntimeLimits.consumed(value) }
        let total = nodes + LoomRuntimeLimits.consumed(added) - 1
        guard total <= LoomRuntimeLimits.valueNodes else { return false }
        value = .null
        items.append(contentsOf: more)
        value = .list(items)
        nodes = total
        return true
    }

    static func toInt(_ d: Double) -> Value {
        guard d.isFinite, abs(d) < 9.2e18 else { return .double(d) }
        return .int(Int(d))
    }

    static let entryShape = LoomShape.builder(["key", "value"])

    static func entries(_ value: Value) -> Value {
        guard case let .record(record) = value else { return value }
        return .list(record.map { entryShape.make(.string($0.key), $0.value) })
    }

    @inline(__always)
    static func field(_ base: Value, _ site: LoomFieldSite) -> Value {
        if case let .record(r) = base { return site.read(r) }
        return field(base, site.name)
    }

    static func field(_ base: Value, _ name: String) -> Value {
        switch base {
        case let .record(r): return r[name] ?? .null
        case let .list(l):
            switch name {
            case "count": return .int(l.count)
            case "first": return l.first ?? .null
            case "last": return l.last ?? .null
            case "isEmpty": return .bool(l.isEmpty)
            default: return .null
            }
        case let .string(s):
            switch name {
            case "count": return s.utf8.count > stringLimit ? .null : .int(s.count)
            case "isEmpty": return .bool(s.isEmpty)
            case "upper": return string(s.uppercased())
            case "lower": return string(s.lowercased())
            default: return .null
            }
        default: return .null
        }
    }

    static func subscriptValue(_ base: Value, _ i: Value) -> Value {
        switch base {
        case let .list(l):
            guard let i = i.asInt, i >= 0, i < l.count else { return .null }
            return l[i]
        case let .record(r):
            return r[i.text] ?? .null
        case let .string(s):
            guard let i = i.asInt, i >= 0, i < s.count else { return .null }
            return .string(String(s[s.index(s.startIndex, offsetBy: i)]))
        default:
            return .null
        }
    }

    static func numeric(_ a: Value, _ b: Value, _ i: (Int, Int) -> (Int, Bool), _ d: (Double, Double) -> Double) -> Value {
        if case let .int(x) = a, case let .int(y) = b {
            let (r, overflow) = i(x, y)
            return overflow ? .double(d(Double(x), Double(y))) : .int(r)
        }
        guard let x = a.asDouble, let y = b.asDouble else { return .null }
        return .double(d(x, y))
    }

    @inline(__always)
    static func precedes(_ a: Value, _ b: Value, earlier: Bool) -> Bool {
        switch (a, b) {
        case let (.int(x), .int(y)): return earlier ? x <= y : x < y
        case let (.string(x), .string(y)): return earlier ? x <= y : x < y
        default:
            let order = sortOrder(a, b)
            return order == 0 ? earlier : order < 0
        }
    }

    static func sortOrder(_ a: Value, _ b: Value) -> Int {
        compare(a, b) ?? (a.isNull ? 1 : 0) - (b.isNull ? 1 : 0)
    }

    static func compare(_ a: Value, _ b: Value) -> Int? {
        switch (a, b) {
        case let (.string(x), .string(y)): return x < y ? -1 : (x > y ? 1 : 0)
        case let (.int(x), .int(y)): return x < y ? -1 : (x > y ? 1 : 0)
        case let (.int(x), .double(y)): return integerDoubleOrder(x, y)
        case let (.double(x), .int(y)): return -integerDoubleOrder(y, x)
        default:
            guard let x = a.asDouble, let y = b.asDouble else { return nil }
            return x < y ? -1 : (x > y ? 1 : 0)
        }
    }

    @inline(__always)
    static func integerDoubleOrder(_ integer: Int, _ number: Double) -> Int {
        let rounded = Double(integer)
        if rounded < number { return -1 }
        if rounded > number { return 1 }
        if rounded == number {
            guard let exact = Int(exactly: number) else { return -1 }
            return integer < exact ? -1 : (integer > exact ? 1 : 0)
        }
        return 0
    }

    static func equal(_ a: Value, _ b: Value) -> Bool {
        if a == b { return true }
        switch (a, b) {
        case let (.int(integer), .double(number)), let (.double(number), .int(integer)):
            return Int(exactly: number) == integer
        default: return false
        }
    }

    @inline(__always)
    static func binary(_ op: BinaryOp, _ a: Value, _ b: Value) -> Value {
        switch (a, b) {
        case let (.int(x), .int(y)): if let r = integers(op, x, y) { return r }
        case let (.double(x), .double(y)): if let r = doubles(op, x, y) { return r }
        case let (.int(x), .double(y)):
            if let r = mixedComparison(op, x, y, integerFirst: true) ?? doubles(op, Double(x), y) { return r }
        case let (.double(x), .int(y)):
            if let r = mixedComparison(op, y, x, integerFirst: false) ?? doubles(op, x, Double(y)) { return r }
        default: break
        }
        return mixed(op, a, b)
    }

    @inline(__always)
    private static func mixedComparison(_ op: BinaryOp, _ integer: Int, _ number: Double, integerFirst: Bool) -> Value? {
        switch (op, integerFirst) {
        case (.eq, _): return .bool(Int(exactly: number) == integer)
        case (.ne, _): return .bool(Int(exactly: number) != integer)
        case (.lt, true), (.gt, false): return .bool(integerDoubleOrder(integer, number) < 0)
        case (.le, true), (.ge, false): return .bool(integerDoubleOrder(integer, number) <= 0)
        case (.gt, true), (.lt, false): return .bool(integerDoubleOrder(integer, number) > 0)
        case (.ge, true), (.le, false): return .bool(integerDoubleOrder(integer, number) >= 0)
        default: return nil
        }
    }

    @inline(__always)
    static func doubles(_ op: BinaryOp, _ x: Double, _ y: Double) -> Value? {
        switch op {
        case .add: return .double(x + y)
        case .sub: return .double(x - y)
        case .mul: return .double(x * y)
        case .div: return y != 0 ? .double(x / y) : .null
        case .lt: return .bool(x < y)
        case .le: return .bool(!(x > y))
        case .gt: return .bool(x > y)
        case .ge: return .bool(!(x < y))
        case .eq: return .bool(x == y)
        case .ne: return .bool(x != y)
        default: return nil
        }
    }

    @inline(__always)
    static func integers(_ op: BinaryOp, _ x: Int, _ y: Int) -> Value? {
        switch op {
        case .add:
            let (r, o) = x.addingReportingOverflow(y)
            return o ? nil : .int(r)
        case .sub:
            let (r, o) = x.subtractingReportingOverflow(y)
            return o ? nil : .int(r)
        case .mul:
            let (r, o) = x.multipliedReportingOverflow(by: y)
            return o ? nil : .int(r)
        case .mod:
            return y == 0 || (x == .min && y == -1) ? .null : .int(x % y)
        case .eq: return .bool(x == y)
        case .ne: return .bool(x != y)
        case .lt: return .bool(x < y)
        case .le: return .bool(x <= y)
        case .gt: return .bool(x > y)
        case .ge: return .bool(x >= y)
        case .and: return .int(x != 0 ? y : x)
        case .or: return .int(x != 0 ? x : y)
        case .coalesce: return .int(x)
        case .div: return nil
        }
    }

    static func mixed(_ op: BinaryOp, _ a: Value, _ b: Value) -> Value {
        switch op {
        case .add:
            if case let .string(x) = a { return joined(x, b.text) }
            if case let .string(y) = b { return joined(a.text, y) }
            if case let .list(x) = a, case let .list(y) = b, x.count + y.count <= collectionLimit { return admitted(.list(x + y)) }
            return numeric(a, b, { $0.addingReportingOverflow($1) }, +)
        case .sub: return numeric(a, b, { $0.subtractingReportingOverflow($1) }, -)
        case .mul: return numeric(a, b, { $0.multipliedReportingOverflow(by: $1) }, *)
        case .div:
            if case let .int(x) = a, case let .int(y) = b {
                if y == 0 { return .null }
                if !(x == .min && y == -1), x % y == 0 { return .int(x / y) }
            }
            guard let x = a.asDouble, let y = b.asDouble, y != 0 else { return .null }
            return .double(x / y)
        case .mod:
            if case let .int(x) = a, case let .int(y) = b {
                if y == 0 || (x == .min && y == -1) { return .null }
                return .int(x % y)
            }
            guard let x = a.asDouble, let y = b.asDouble, y != 0 else { return .null }
            return .double(x.truncatingRemainder(dividingBy: y))
        case .eq: return .bool(equal(a, b))
        case .ne: return .bool(!equal(a, b))
        case .lt: return .bool((compare(a, b) ?? 0) < 0)
        case .le: return .bool(compare(a, b).map { $0 <= 0 } ?? false)
        case .gt: return .bool((compare(a, b) ?? 0) > 0)
        case .ge: return .bool(compare(a, b).map { $0 >= 0 } ?? false)
        case .and: return a.isTruthy ? b : a
        case .or: return a.isTruthy ? a : b
        case .coalesce: return a == .null ? b : a
        }
    }

    static func joined(_ a: String, _ b: String) -> Value {
        a.utf8.count + b.utf8.count > stringLimit ? .null : .string(a + b)
    }

    public static func fill(_ format: String, _ values: [String]) -> String? {
        guard format.utf8.count <= stringLimit else { return nil }
        let bytes = Array(format.utf8)
        var out: [UInt8] = []
        var next = 0

        func number(_ from: Int) -> (value: Int, end: Int)? {
            var j = from, n = 0
            while j < bytes.count, j - from < 3, bytes[j] >= 48, bytes[j] <= 57 {
                n = n * 10 + Int(bytes[j] - 48)
                j += 1
            }
            return j > from ? (n, j) : nil
        }

        func conversion(_ from: Int) -> Int? {
            var j = from
            while j < bytes.count, j - from < 2, bytes[j] == UInt8(ascii: "l") { j += 1 }
            guard j < bytes.count, bytes[j] == UInt8(ascii: "d") || j == from && bytes[j] == UInt8(ascii: "@") else { return nil }
            return j + 1
        }

        func replacement(at i: Int) -> (text: String, end: Int)? {
            if bytes[i] == UInt8(ascii: "%"), i + 1 < bytes.count {
                if bytes[i + 1] == UInt8(ascii: "%") { return ("%", i + 2) }
                if next < values.count, let end = conversion(i + 1) {
                    let value = values[next]
                    next += 1
                    return (value, end)
                }
                if let (n, dollar) = number(i + 1), dollar < bytes.count, bytes[dollar] == UInt8(ascii: "$"),
                   let end = conversion(dollar + 1), n >= 1, n <= values.count {
                    return (values[n - 1], end)
                }
            } else if bytes[i] == UInt8(ascii: "{"), let (n, end) = number(i + 1),
                      end < bytes.count, bytes[end] == UInt8(ascii: "}"), n < values.count {
                return (values[n], end + 1)
            }
            return nil
        }

        var literalStart = 0
        var i = 0
        while i < bytes.count {
            guard let match = replacement(at: i) else { i += 1; continue }
            let literal = bytes[literalStart..<i]
            let text = match.text.utf8
            guard out.count + literal.count + text.count <= stringLimit else { return nil }
            out.append(contentsOf: literal)
            out.append(contentsOf: text)
            i = match.end
            literalStart = i
        }
        if literalStart == 0 { return format }
        let tail = bytes[literalStart...]
        guard out.count + tail.count <= stringLimit else { return nil }
        out.append(contentsOf: tail)
        return String(decoding: out, as: UTF8.self)
    }

    private static func sortedByCase(_ list: [Value], _ site: LoomFieldSite) -> [Value] {
        var size = 0
        for case let .string(text) in list {
            size += text.utf8.count
            guard size <= stringLimit else { return list.sorted { sortOrder(field($0, site), field($1, site)) < 0 } }
        }
        let keys = list.map { value -> Value in
            guard case .string = value else { return field(value, site) }
            return site.name == "upper" ? LoomText.upper(value) : LoomText.lower(value)
        }
        return list.indices.sorted { sortOrder(keys[$0], keys[$1]) < 0 }.map { list[$0] }
    }

    private static func precedesASCII(_ lhs: String, _ rhs: String, upper: Bool) -> Bool {
        func converted(_ byte: UInt8) -> UInt8 {
            if upper { return byte >= 97 && byte <= 122 ? byte - 32 : byte }
            return byte >= 65 && byte <= 90 ? byte + 32 : byte
        }

        let prefixLimit = 32
        var left = lhs.utf8.makeIterator()
        var right = rhs.utf8.makeIterator()
        for _ in 0..<prefixLimit {
            guard let a = left.next(), let b = right.next() else { return lhs.utf8.count < rhs.utf8.count }
            if a == b { continue }
            let x = converted(a)
            let y = converted(b)
            if x != y { return x < y }
        }
        if upper { return lhs.uppercased() < rhs.uppercased() }
        return lhs.lowercased() < rhs.lowercased()
    }

    static func contains(_ a0: Value, _ a1: Value) -> Value {
        switch a0 {
        case let .list(items):
            if case let .int(target) = a1 {
                return .bool(items.contains { item in
                    switch item {
                    case let .int(value): return value == target
                    case let .double(value): return Int(exactly: value) == target
                    default: return false
                    }
                })
            }
            return .bool(items.contains { equal($0, a1) })
        case let .string(s):
            return .bool(LoomText.contains(s, a1.text))
        case let .record(r): return .bool(r[a1.text] != nil)
        default: return .bool(false)
        }
    }

    static func call(_ fn: Builtin, _ args: [Value], _ env: LoomEnvironment?) -> Value {
        call(fn, ValueBuffer(args), env)
    }

    static func least(_ a: Value, _ b: Value) -> Value {
        if a.isNull { return b }
        return !b.isNull && (compare(b, a) ?? 0) < 0 ? b : a
    }

    static func greatest(_ a: Value, _ b: Value) -> Value {
        if a.isNull { return b }
        return !b.isNull && (compare(a, b) ?? 0) < 0 ? b : a
    }

    static func clamp(_ value: Value, _ low: Value, _ high: Value) -> Value {
        guard let below = compare(value, low), let above = compare(value, high),
              let bounds = compare(low, high), bounds <= 0 else { return .null }
        return below < 0 ? low : above > 0 ? high : value
    }

    static func number(_ fn: Builtin, _ a: Value, _ b: Value) -> Value {
        switch fn {
        case .abs:
            if case let .int(i) = a, i != .min { return .int(Swift.abs(i)) }
            return a.asDouble.map { .double(Swift.abs($0)) } ?? .null
        case .round, .floor, .ceil:
            if case .int = a { return a }
            guard let number = a.asDouble else { return .null }
            if fn == .floor { return toInt(number.rounded(.down)) }
            if fn == .ceil { return toInt(number.rounded(.up)) }
            return toInt(number.rounded())
        case .sin: return a.asDouble.map { .double(Foundation.sin($0)) } ?? .null
        case .cos: return a.asDouble.map { .double(Foundation.cos($0)) } ?? .null
        case .tan: return a.asDouble.map { .double(Foundation.tan($0)) } ?? .null
        case .atan2:
            guard let y = a.asDouble, let x = b.asDouble else { return .null }
            return .double(Foundation.atan2(y, x))
        case .sqrt:
            guard let x = a.asDouble, x >= 0 else { return .null }
            return .double(x.squareRoot())
        case .pow:
            if case let .int(base) = a, case let .int(exponent) = b, let power = integerPower(base, exponent) { return .int(power) }
            guard let x = a.asDouble, let y = b.asDouble else { return .null }
            let r = Foundation.pow(x, y)
            return r.isFinite ? .double(r) : .null
        default: return .null
        }
    }

    static func call(_ fn: Builtin, _ args: ValueBuffer, _ env: LoomEnvironment?) -> Value {
        let a0 = args.first ?? .null
        let a1 = args.count > 1 ? args[1] : .null
        switch fn {
        case .count:
            switch a0 {
            case let .list(l): return .int(l.count)
            case let .string(s): return .int(s.count)
            case let .record(r): return .int(r.count)
            case let .spans(s): return .int(s.count)
            default: return .int(0)
            }
        case .utf16: return .int(a0.text.utf16.count)
        case .str: return string(a0.text)
        case .upper: return LoomText.upper(a0)
        case .lower: return LoomText.lower(a0)
        case .min:
            if args.count == 2 { return least(a0, a1) }
            return (args.count == 1 ? (a0.asList ?? []) : Array(args)).filter { !$0.isNull }.min { (compare($0, $1) ?? 0) < 0 } ?? .null
        case .max:
            if args.count == 2 { return greatest(a0, a1) }
            return (args.count == 1 ? (a0.asList ?? []) : Array(args)).filter { !$0.isNull }.max { (compare($0, $1) ?? 0) < 0 } ?? .null
        case .abs, .round, .floor, .ceil, .sin, .cos, .tan, .atan2, .sqrt, .pow:
            return number(fn, a0, a1)
        case .fixed:
            let digits = Swift.max(0, Swift.min(10, a1.asInt ?? 0))
            if case let .int(integer) = a0 {
                let fraction = digits == 0 ? "" : "." + String(repeating: "0", count: digits)
                return .string(String(integer) + fraction)
            }
            return .string(FixedText.string(a0.asDouble ?? 0, digits: digits))
        case .contains:
            return contains(a0, a1)
        case .join:
            let separator = args.count > 1 ? a1.text : ", "
            let separatorBytes = separator.utf8.count
            var out = ""
            for (i, v) in (a0.asList ?? []).enumerated() {
                let t = v.text
                let addedBytes = t.utf8.count + (i > 0 ? separatorBytes : 0)
                guard out.utf8.count + addedBytes <= stringLimit else { return .null }
                if i > 0 { out += separator }
                out += t
            }
            return .string(out)
        case .l10n:
            if args.count > 1, let s = env?.formatted(a0.text, Array(args.dropFirst())) { return string(s) }
            let format = env?.localized(a0.text) ?? a0.text
            if args.count == 1 { return string(format) }
            let values = args.dropFirst().map { $0.text }
            return fill(format, values).map(Value.string) ?? .null
        case .plural:
            let n = a0.asInt ?? 0
            let forms = Array(args.dropFirst())
            guard !forms.isEmpty else { return .null }
            let n10 = Int(n.magnitude % 10), n100 = Int(n.magnitude % 100)
            let idx: Int
            if forms.count >= 3 {
                idx = n10 == 1 && n100 != 11 ? 0 : (n10 >= 2 && n10 <= 4 && !(n100 >= 12 && n100 <= 14) ? 1 : 2)
            } else {
                idx = n.magnitude == 1 ? 0 : forms.count - 1
            }
            let form = forms[idx].text
            let formBytes = form.utf8.count
            guard formBytes <= stringLimit else { return .null }
            let number = String(n)
            let marks = form.utf8.reduce(0) { $1 == 35 ? $0 + 1 : $0 }
            let extraBytes = marks * (number.utf8.count - 1)
            guard extraBytes <= stringLimit - formBytes else { return .null }
            return .string(form.replacingOccurrences(of: "#", with: number))
        case .range:
            let lo = args.count > 1 ? (a0.asInt ?? 0) : 0
            let hi = args.count > 1 ? (a1.asInt ?? 0) : (a0.asInt ?? 0)
            guard hi > lo else { return .list([]) }
            let span = hi.subtractingReportingOverflow(lo)
            let n = span.overflow ? collectionLimit : Swift.min(span.partialValue, collectionLimit)
            return .list((0..<n).map { .int(lo + $0) })
        case .first: return a0.asList?.first ?? .null
        case .last: return a0.asList?.last ?? .null
        case .sum:
            if args.count > 1 {
                let items: [Value]
                switch a0 {
                case let .list(values): items = values
                case let .record(entries): items = entries.map { entryShape.make(.string($0.key), $0.value) }
                default: return .int(0)
                }
                let site = LoomFieldSite.make(a1.text)
                var result: Value = .int(0)
                for value in items { result = binary(.add, result, field(value, site)) }
                return result
            }
            guard let list = a0.asList else { return .int(0) }
            var total = 0
            for index in list.indices {
                if case let .int(integer) = list[index] {
                    let (next, overflow) = total.addingReportingOverflow(integer)
                    if !overflow {
                        total = next
                        continue
                    }
                }
                var result = binary(.add, .int(total), list[index])
                var next = index + 1
                if case var .double(sum) = result {
                    numbers: while next < list.count {
                        switch list[next] {
                        case let .double(number): sum += number
                        case let .int(integer): sum += Double(integer)
                        default: break numbers
                        }
                        next += 1
                    }
                    result = .double(sum)
                }
                for value in list[next...] { result = binary(.add, result, value) }
                return result
            }
            return .int(total)
        case .sort:
            guard let l = a0.asList else { return .null }
            guard args.count > 1 else {
                if let order = LoomSortKeys.order(of: l) { return .list(order.map { l[$0] }) }
                return .list(l.sorted { sortOrder($0, $1) < 0 })
            }
            let site = LoomFieldSite.make(a1.text)
            if (site.name == "upper" || site.name == "lower"), l.contains(where: { $0.asString != nil }) {
                if l.allSatisfy({ value in
                    guard case let .string(text) = value, text.utf8.count <= stringLimit else { return false }
                    return text.utf8.count == text.utf16.count
                }) {
                    let upper = site.name == "upper"
                    return .list(l.sorted { a, b in
                        guard case let .string(lhs) = a, case let .string(rhs) = b else { return false }
                        return precedesASCII(lhs, rhs, upper: upper)
                    })
                }
                return .list(sortedByCase(l, site))
            }
            let keys = l.map { field($0, site) }
            let order = LoomSortKeys.order(of: keys) ?? l.indices.sorted { sortOrder(keys[$0], keys[$1]) < 0 }
            return .list(order.map { l[$0] })
        case .reverse:
            if case let .string(s) = a0 { return string(String(s.reversed())) }
            return .list((a0.asList ?? []).reversed())
        case .slice:
            guard let l = a0.asList else { return .null }
            let from = Swift.max(0, Swift.min(l.count, a1.asInt ?? 0))
            let to = args.count > 2 ? Swift.max(from, Swift.min(l.count, args[2].asInt ?? l.count)) : l.count
            return .list(Array(l[from..<to]))
        case .filterEq:
            guard let l = a0.asList, args.count >= 3 else { return a0 }
            let site = LoomFieldSite.make(a1.text)
            let target = args[2]
            return .list(l.filter { equal(field($0, site), target) })
        case .keys:
            if case let .record(r) = a0 { return .list(r.keys.map { .string($0) }) }
            return .list([])
        case .trim: return LoomText.trim(a0)
        case .isEmpty: return .bool(!a0.isTruthy)
        case .hex:
            let i = a0.asInt ?? 0
            return .string(String(i, radix: 16))
        case .compact:
            let n = a0.asDouble ?? 0
            let absn = Swift.abs(n)
            if absn >= 999_950_000 { return .string(FixedText.string(n / 1_000_000_000, digits: 1) + "B") }
            if absn >= 999_950 { return .string(FixedText.string(n / 1_000_000, digits: 1) + "M") }
            if absn >= 10_000 { return .string(FixedText.string(n / 1000, digits: 1) + "K") }
            return .string(Value.double(n).text)
        case .color:
            return colorValue(args)
        case .hsl:
            let n = args.map { $0.asDouble ?? 0 }
            guard n.count >= 3 else { return .null }
            return .string(ColorRef.rgba(ColorRef.hsl(n[0], n[1], n[2], n.count > 3 ? n[3] : 1)).string)
        case .substring:
            return .string(LoomText.substring(a0.text, from: Swift.max(0, a1.asInt ?? 0), to: args.count > 2 ? args[2].asInt : nil))
        case .padStart, .padEnd:
            let s = a0.text
            let pad = args.count > 2 ? args[2].text : " "
            let width = Swift.max(0, Swift.min(a1.asInt ?? 0, stringLimit))
            let missing = width - s.count
            guard missing > 0, !pad.isEmpty else { return .string(s) }
            let repetitions = missing / pad.count
            let tail = pad.prefix(missing % pad.count)
            let padBytes = pad.utf8.count
            guard repetitions <= stringLimit / padBytes, repetitions * padBytes + tail.utf8.count + s.utf8.count <= stringLimit else { return .null }
            let fill = String(repeating: pad, count: repetitions) + tail
            return .string(fn == .padStart ? fill + s : s + fill)
        case .random:
            (env as? LoomSeedObserver)?.seed(a0.asInt ?? 0)
            var random = LoomParticleRandom(UInt64(bitPattern: Int64(a0.asInt ?? 0)))
            let unit = random.unit()
            if let n = a1.asInt, args.count > 1, n > 0 { return .int(Int(unit * Double(n))) }
            return .double(unit)
        default: return standardCall(fn, args, env)
        }
    }

    static func colorValue(_ args: ValueBuffer) -> Value {
        guard let first = args.first, let base = ColorRef.operand(first) else { return .null }
        var c = base
        var rest = args.dropFirst()
        if let second = rest.first, case .string = second {
            guard var dark = ColorRef.operand(second) else { return .null }
            var light = base
            if case let .themed(side, _) = light { light = side }
            if case let .themed(_, side) = dark { dark = side }
            c = .themed(light, dark)
            rest = rest.dropFirst()
        }
        if case let .list(fixed)? = rest.first {
            guard let alpha = fixed.first?.asDouble, let made = ColorRef.withAlpha(c, alpha) else { return .null }
            c = made
        } else if let o = rest.first?.asDouble {
            c = ColorRef.withOpacity(c, o)
        }
        let s = c.string
        return ColorRef.fits(s) ? .string(s) : .null
    }
}
