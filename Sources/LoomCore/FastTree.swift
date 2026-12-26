import Foundation

protocol FastTreeContext {
    var environment: LoomEnvironment? { get }
}

struct PureTreeContext: FastTreeContext {
    var environment: LoomEnvironment? { nil }
}

struct HostTreeContext: FastTreeContext {
    let environment: LoomEnvironment?
}

final class FastTree {
    enum Node {
        case operand(Operand)
        case field(Int32, LoomFieldSite)
        case unary(UnaryOp, Int32)
        case binary(BinaryOp, Int32, Int32)
        case shortCircuit(BinaryOp, Int32, Int32)
        case ternary(Int32, Int32, Int32)
        case concat(Int32, Int32)
        case call(Builtin, Int32, Int32)
        case host(Int32, Int32, Int32)
    }

    enum ScalarCode: UInt8 {
        case constant, slot, local, field, slotField, unary, binary, call, branch, take, takeQuiet, jump, decide
    }

    struct ScalarOp {
        var op: ScalarCode = .constant
        var unary: UnaryOp = .not
        var binary: BinaryOp = .add
        var builtin: Builtin = .count
        var dst: UInt8 = 0
        var a: UInt8 = 0
        var b: UInt8 = 0
        var tag: UInt8 = 0
        var target: UInt16 = 0
        var index: Int32 = 0
        var bits: UInt64 = 0

        @inline(__always)
        var constant: KS { KS(bits: bits, tag: tag) }
    }

    static let maxNodes = 64

    private let nodes: [Node]
    private let kids: [Int32]
    private let registers: Int
    private var scratch: [KS] = []
    private let program: [ScalarOp]
    private let programSteps: Int
    private let fields: [LoomFieldSite]
    private let root: Int32
    let usesEnvironment: Bool

    private init(nodes: [Node], kids: [Int32], root: Int32, usesEnvironment: Bool) {
        self.nodes = nodes
        self.kids = kids
        registers = nodes.count
        (program, programSteps, fields) = FastTree.program(nodes, kids, root) ?? ([], 0, [])
        self.root = root
        self.usesEnvironment = usesEnvironment
    }

    static func build(_ code: [Instr]) -> FastTree? {
        guard code.count >= 2, code.count <= maxNodes * 2 else { return nil }
        var nodes: [Node] = []
        var kids: [Int32] = []
        func add(_ n: Node) -> Int32 {
            nodes.append(n)
            return Int32(nodes.count - 1)
        }
        func take(_ n: Int, _ stack: inout [Int32]) -> Int32? {
            guard n <= stack.count else { return nil }
            let first = Int32(kids.count)
            kids.append(contentsOf: stack.suffix(n))
            stack.removeLast(n)
            return first
        }
        func parse(_ start: Int, _ end: Int, _ depth: Int) -> Int32? {
            guard depth < 16 else { return nil }
            var stack: [Int32] = []
            var pc = start
            while pc < end {
                switch code[pc] {
                case let .push(v):
                    stack.append(add(.operand(.constant(v))))
                case let .slot(s):
                    if pc + 1 < end, case let .field(f) = code[pc + 1] {
                        stack.append(add(.operand(.slotField(Int(s), f))))
                        pc += 1
                    } else {
                        stack.append(add(.operand(.slot(Int(s)))))
                    }
                case let .local(l):
                    if pc + 1 < end, case let .field(f) = code[pc + 1] {
                        stack.append(add(.operand(.localField(Int(l), f))))
                        pc += 1
                    } else {
                        stack.append(add(.operand(.local(Int(l)))))
                    }
                case let .field(f):
                    guard let base = stack.popLast() else { return nil }
                    stack.append(add(.field(base, f)))
                case let .unary(op):
                    guard let a = stack.popLast() else { return nil }
                    stack.append(add(.unary(op, a)))
                case let .binary(op):
                    guard stack.count >= 2 else { return nil }
                    let b = stack.removeLast(), a = stack.removeLast()
                    stack.append(add(.binary(op, a, b)))
                case let .jumpIfFalse(target):
                    let t = Int(target)
                    guard let c = stack.popLast(), t > pc + 1, t <= end, case let .jump(to) = code[t - 1] else { return nil }
                    let e = Int(to)
                    guard e >= t, e <= end, let a = parse(pc + 1, t - 1, depth + 1), let b = parse(t, e, depth + 1) else { return nil }
                    stack.append(add(.ternary(c, a, b)))
                    pc = e
                    continue
                case let .shortCircuit(op, target):
                    let t = Int(target)
                    guard let a = stack.popLast(), t > pc + 1, t <= end, let b = parse(pc + 1, t, depth + 1) else { return nil }
                    stack.append(add(.shortCircuit(op, a, b)))
                    guard nodes.count <= maxNodes else { return nil }
                    pc = t
                    continue
                case let .concat(n):
                    guard let first = take(Int(n), &stack) else { return nil }
                    stack.append(add(.concat(first, Int32(n))))
                case let .call(fn, n):
                    guard let first = take(Int(n), &stack) else { return nil }
                    stack.append(add(.call(fn, first, Int32(n))))
                case let .host(index, n):
                    guard let first = take(Int(n), &stack) else { return nil }
                    stack.append(add(.host(index, first, Int32(n))))
                default:
                    return nil
                }
                guard nodes.count <= maxNodes else { return nil }
                pc += 1
            }
            return stack.count == 1 ? stack[0] : nil
        }
        guard let parsed = parse(0, code.count, 0) else { return nil }
        let usesEnvironment = nodes.contains { node in
            switch node {
            case let .call(fn, _, _): return scalarArguments(fn) == nil
            case .host: return true
            default: return false
            }
        }
        return FastTree(nodes: nodes, kids: kids, root: parsed, usesEnvironment: usesEnvironment)
    }

    private static func scalarArguments(_ fn: Builtin) -> Int32? {
        switch fn {
        case .abs, .round, .floor, .ceil, .sin, .cos, .tan, .sqrt: return 1
        case .min, .max, .atan2, .pow: return 2
        case .clamp: return 3
        default: return nil
        }
    }

    private static func program(_ nodes: [Node], _ kids: [Int32], _ root: Int32) -> ([ScalarOp], Int, [LoomFieldSite])? {
        if case .operand = nodes[Int(root)] { return nil }
        var code: [ScalarOp] = []
        var fields: [LoomFieldSite] = []
        var total = 0
        code.reserveCapacity(nodes.count * 2)
        func emit(_ i: Int32) -> Bool {
            var o = ScalarOp()
            o.dst = UInt8(i)
            total += 1
            switch nodes[Int(i)] {
            case let .operand(.constant(v)):
                guard let x = KS(v) else { return false }
                (o.tag, o.bits) = (x.tag, x.bits)
            case let .operand(.slot(x)):
                (o.op, o.index) = (.slot, Int32(truncatingIfNeeded: x))
            case let .operand(.local(x)):
                (o.op, o.index) = (.local, Int32(truncatingIfNeeded: x))
            case let .operand(.slotField(x, f)), let .operand(.localField(x, f)):
                if case .operand(.slotField) = nodes[Int(i)] { o.op = .slotField } else { o.op = .field }
                (o.index, o.target) = (Int32(truncatingIfNeeded: x), UInt16(fields.count))
                fields.append(f)
                total += 1
            case let .unary(op, a):
                guard emit(a) else { return false }
                (o.op, o.unary, o.a) = (.unary, op, UInt8(a))
            case let .binary(op, a, b):
                guard emit(a), emit(b) else { return false }
                (o.op, o.binary, o.a, o.b) = (.binary, op, UInt8(a), UInt8(b))
            case let .call(fn, first, count):
                guard count == scalarArguments(fn) else { return false }
                let args = kids[Int(first)..<Int(first + count)]
                for a in args { guard emit(a) else { return false } }
                (o.op, o.builtin, o.a) = (.call, fn, UInt8(args.first!))
                o.b = count > 1 ? UInt8(args[args.startIndex + 1]) : o.a
                o.target = count > 2 ? UInt16(args[args.startIndex + 2]) : UInt16(o.a)
            case let .shortCircuit(op, a, b):
                guard emit(a) else { return false }
                let at = code.count
                (o.op, o.binary, o.a) = (.decide, op, UInt8(a))
                code.append(o)
                guard emit(b) else { return false }
                (o.op, o.a) = (.takeQuiet, UInt8(b))
                code[at].target = UInt16(code.count + 1)
            case let .ternary(c, a, b):
                guard emit(c) else { return false }
                let at = code.count
                (o.op, o.a) = (.branch, UInt8(c))
                code.append(o)
                guard emit(a) else { return false }
                (o.op, o.a) = (.take, UInt8(a))
                code.append(o)
                total += 1
                let end = code.count
                o.op = .jump
                code.append(o)
                code[at].target = UInt16(code.count)
                guard emit(b) else { return false }
                (o.op, o.a) = (.takeQuiet, UInt8(b))
                code[end].target = UInt16(code.count + 1)
            case .field, .concat, .host: return false
            }
            code.append(o)
            return true
        }
        return emit(root) ? (code, total, fields) : nil
    }

    @inline(never)
    private static func run(_ program: [ScalarOp], _ fields: [LoomFieldSite], _ r: inout [KS], _ result: Int, _ slots: [Value], _ locals: ValueBuffer, _ steps: inout Int) -> KS? {
        do {
            var s = steps
            var pc = 0
            let end = program.count
            while pc >= 0 && pc < end {
                let o = program[pc]
                pc += 1
                switch o.op {
                case .constant:
                    s += 1
                    r[Int(o.dst)] = o.constant
                case .slot:
                    s += 1
                    let i = Int(o.index)
                    guard let v = i >= 0 && i < slots.count ? KS(slots[i]) : .null else { return nil }
                    r[Int(o.dst)] = v
                case .local:
                    s += 1
                    guard let v = KS(locals.at(Int(o.index)) ?? .null) else { return nil }
                    r[Int(o.dst)] = v
                case .field:
                    guard let v = field(fields[Int(o.target)], Int(o.index), locals) else { return nil }
                    s += 2
                    r[Int(o.dst)] = v
                case .slotField:
                    guard let v = field(fields[Int(o.target)], Int(o.index), ValueBuffer(slots)) else { return nil }
                    s += 2
                    r[Int(o.dst)] = v
                case .unary:
                    s += 1
                    let v = r[Int(o.a)]
                    switch o.unary {
                    case .not: r[Int(o.dst)] = .bool(!v.isTruthy)
                    case .neg:
                        if let x = v.int, x != .min { r[Int(o.dst)] = .int(0 &- x) } else { r[Int(o.dst)] = .double(-(v.asDouble ?? 0)) }
                    }
                case .binary:
                    s += 1
                    r[Int(o.dst)] = KMath.binary(o.binary, r[Int(o.a)], r[Int(o.b)])
                case .call:
                    s += 1
                    guard let v = call(o.builtin, r[Int(o.a)], r[Int(o.b)], r[Int(o.target)]) else { return nil }
                    r[Int(o.dst)] = v
                case .branch:
                    s += 1
                    if !r[Int(o.a)].isTruthy { pc = Int(o.target) }
                case .take:
                    s += 1
                    r[Int(o.dst)] = r[Int(o.a)]
                case .takeQuiet:
                    r[Int(o.dst)] = r[Int(o.a)]
                case .jump:
                    pc = Int(o.target)
                case .decide:
                    s += 1
                    let v = r[Int(o.a)]
                    if VM.decides(o.binary, v.value) {
                        r[Int(o.dst)] = v
                        pc = Int(o.target)
                    }
                }
            }
            steps = s
            return r[result]
        }
    }

    func eval(_ slots: [Value], _ locals: [Value], _ env: LoomEnvironment?, _ steps: inout Int) -> Value {
        eval(slots, ValueBuffer(locals), env, &steps)
    }

    func eval(_ slots: [Value], _ locals: ValueBuffer, _ env: LoomEnvironment?, _ steps: inout Int) -> Value {
        if !program.isEmpty && steps + programSteps <= VM.stepLimit {
            var r: [KS] = []
            swap(&r, &scratch)
            if r.count != registers { r = [KS](repeating: .null, count: registers) }
            let v = FastTree.run(program, fields, &r, Int(root), slots, locals, &steps)
            swap(&r, &scratch)
            if let v { return v.value }
        }
        return usesEnvironment ? FastTree.eval(nodes, kids, root, slots, locals, HostTreeContext(environment: env), &steps) ?? .null : FastTree.eval(nodes, kids, root, slots, locals, PureTreeContext(), &steps) ?? .null
    }

    @inline(__always)
    private static func step(_ steps: inout Int, _ by: Int = 1) -> Bool {
        steps += by
        return steps <= VM.stepLimit
    }

    private static func eval<C: FastTreeContext>(_ n: [Node], _ k: [Int32], _ i: Int32, _ slots: [Value], _ locals: ValueBuffer, _ env: C, _ steps: inout Int) -> Value? {
        switch n[Int(i)] {
        case let .operand(o):
            switch o {
            case let .constant(v):
                guard step(&steps) else { return nil }
                return v
            case let .slot(s):
                guard step(&steps) else { return nil }
                return s >= 0 && s < slots.count ? slots[s] : .null
            case let .local(l):
                guard step(&steps) else { return nil }
                return locals.at(l) ?? .null
            case let .localField(l, f):
                guard step(&steps, 2) else { return nil }
                guard let base = locals.at(l) else { return .null }
                return field(base, f, &steps)
            case let .slotField(x, f):
                guard step(&steps, 2) else { return nil }
                guard x >= 0 && x < slots.count else { return .null }
                return field(slots[x], f, &steps)
            }
        case let .field(b, f):
            guard let base = eval(n, k, b, slots, locals, env, &steps), step(&steps) else { return nil }
            return field(base, f, &steps)
        case let .unary(op, a):
            guard let v = eval(n, k, a, slots, locals, env, &steps), step(&steps) else { return nil }
            switch op {
            case .not: return .bool(!v.isTruthy)
            case .neg:
                if case let .int(x) = v, x != .min { return .int(0 &- x) }
                return .double(-(v.asDouble ?? 0))
            }
        case let .binary(op, x, y):
            guard let a = eval(n, k, x, slots, locals, env, &steps), let b = eval(n, k, y, slots, locals, env, &steps), step(&steps) else { return nil }
            steps += VM.binaryCost(op, a, b)
            return VM.binary(op, a, b)
        case let .shortCircuit(op, x, y):
            guard let a = eval(n, k, x, slots, locals, env, &steps), step(&steps) else { return nil }
            if VM.decides(op, a) { return a }
            return eval(n, k, y, slots, locals, env, &steps)
        case let .ternary(c, x, y):
            guard let cond = eval(n, k, c, slots, locals, env, &steps), step(&steps) else { return nil }
            if cond.isTruthy {
                guard let v = eval(n, k, x, slots, locals, env, &steps), step(&steps) else { return nil }
                return v
            }
            return eval(n, k, y, slots, locals, env, &steps)
        case let .concat(first, count):
            var s = ""
            var fits = true
            var j = Int(first)
            let end = j + Int(count)
            while j < end {
                guard let v = eval(n, k, k[j], slots, locals, env, &steps) else { return nil }
                j += 1
                guard fits else { continue }
                let t = v.text
                fits = s.utf8.count + t.utf8.count <= VM.stringLimit
                if fits { s += t }
            }
            guard step(&steps) else { return nil }
            steps += s.utf8.count >> 5
            return fits ? .string(s) : .null
        case let .call(fn, first, count):
            return call(n, k, fn, first, count, slots, locals, env, &steps)
        case let .host(index, first, count):
            return host(n, k, index, first, count, slots, locals, env, &steps)
        }
    }

    @inline(__always)
    private static func field(_ base: Value, _ site: LoomFieldSite, _ steps: inout Int) -> Value {
        if case .record = base, let v = site.read(value: base) { return v }
        if case let .string(s) = base { steps += s.utf8.count >> 5 }
        return VM.field(base, site.name)
    }

    @inline(never)
    private static func field(_ site: LoomFieldSite, _ l: Int, _ locals: ValueBuffer) -> KS? {
        guard let base = locals.at(l) else { return .null }
        return site.read(value: base).flatMap { KS($0) }
    }

    @inline(never)
    private static func call(_ fn: Builtin, _ a: KS, _ b: KS, _ c: KS) -> KS? {
        switch fn {
        case .min: return KS(VM.least(a.value, b.value))
        case .max: return KS(VM.greatest(a.value, b.value))
        case .clamp: return KS(VM.clamp(a.value, b.value, c.value))
        default: return KS(VM.number(fn, a.value, b.value))
        }
    }

    @inline(never)
    private static func call<C: FastTreeContext>(_ n: [Node], _ k: [Int32], _ fn: Builtin, _ first: Int32, _ count: Int32, _ slots: [Value], _ locals: ValueBuffer, _ env: C, _ steps: inout Int) -> Value? {
        let c = Int(count)
        if c == 1, fn == .lower || fn == .upper {
            guard let value = eval(n, k, k[Int(first)], slots, locals, env, &steps), step(&steps),
                  step(&steps, VM.size(value)) else { return nil }
            return LoomText.changeCase(fn, value)
        }
        if c == 2, fn == .contains {
            guard let base = eval(n, k, k[Int(first)], slots, locals, env, &steps),
                  let part = eval(n, k, k[Int(first) + 1], slots, locals, env, &steps), step(&steps),
                  step(&steps, VM.size(base) + VM.size(part)) else { return nil }
            return VM.contains(base, part)
        }
        var values: [Value] = []
        values.reserveCapacity(c)
        var j = 0
        while j < c {
            guard let v = eval(n, k, k[Int(first) + j], slots, locals, env, &steps) else { return nil }
            values.append(v)
            j += 1
        }
        guard step(&steps) else { return nil }
        let args = ValueBuffer(values)
        steps += VM.cost(fn, args)
        return steps > VM.stepLimit ? nil : VM.call(fn, args, env.environment)
    }

    @inline(never)
    private static func host<C: FastTreeContext>(_ n: [Node], _ k: [Int32], _ index: Int32, _ first: Int32, _ count: Int32, _ slots: [Value], _ locals: ValueBuffer, _ env: C, _ steps: inout Int) -> Value? {
        var args: [Value] = []
        args.reserveCapacity(Int(count))
        var j = Int(first)
        let end = j + Int(count)
        while j < end {
            guard let v = eval(n, k, k[j], slots, locals, env, &steps) else { return nil }
            args.append(v)
            j += 1
        }
        guard step(&steps) else { return nil }
        return env.environment?.host(index, args) ?? .null
    }
}
