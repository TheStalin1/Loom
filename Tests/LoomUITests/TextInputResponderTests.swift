import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TextInputResponderTests: XCTestCase {
    private final class SelectAllReceiver: NSView {
        var received = 0
        override func selectAll(_ sender: Any?) { received += 1 }
    }

    func testEditingActionsWithoutADocumentFieldPassToTheNextResponder() throws {
        let doc = try LoomCompiler.compile("Text(\"plain\")")
        let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let view = LoomView(document: doc, frame: frame)
        for action in [#selector(NSResponder.selectAll(_:)), #selector(NSResponder.uppercaseWord(_:)), #selector(NSResponder.lowercaseWord(_:)), #selector(NSResponder.capitalizeWord(_:))] {
            _ = view.perform(action, with: nil)
        }
        let receiver = SelectAllReceiver(frame: frame)
        receiver.addSubview(view)
        view.selectAll(nil)
        XCTAssertEqual(receiver.received, 1)
    }

    func testFallbackTextFieldExposesItsDisabledStateToAppKit() throws {
        let doc = try LoomCompiler.compile("""
        state locked = true
        state name = ""
        VStack { TextField("Name", text: $name).disabled(locked).id("name") }
        """)
        let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let window = makeWindow(frame: frame, deferred: true)
        defer { window.close() }
        let view = LoomView(document: doc, frame: frame)
        window.contentView = view
        view.updateNow()
        let element = try XCTUnwrap(view.element(id: "name"))
        let field = try XCTUnwrap(view.textField(for: element))
        XCTAssertTrue(element.style.disabled)
        XCTAssertFalse(field.isEnabled)
        XCTAssertFalse(field.isAccessibilityEnabled())
        XCTAssertFalse(view.focusField(id: "name"))
        _ = window.makeFirstResponder(nil)

        view.runtime.set("locked", .bool(false))
        view.updateNow()
        XCTAssertTrue(field.isEnabled)
        XCTAssertTrue(field.isAccessibilityEnabled())
        XCTAssertTrue(view.focusField(id: "name"))
        XCTAssertNotNil(field.currentEditor())

        view.runtime.set("locked", .bool(true))
        view.updateNow()
        XCTAssertFalse(field.isAccessibilityEnabled())
        XCTAssertNil(field.currentEditor())
    }

    func testContextRefreshLeavesFocusAndScrollWhereTheUserPutThem() throws {
        let doc = try LoomCompiler.compile("""
        state taps = 0
        ScrollView {
            VStack {
                Button("Top") { taps += 1 }
                Rect().frame(width: 100, height: 600)
            }
        }.id("scroll")
        """)
        let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let window = makeWindow(frame: frame, deferred: true)
        defer { window.close() }
        let container = NSView(frame: frame)
        window.contentView = container
        let view = LoomView(document: doc, frame: frame)
        let other = NSTextView(frame: .zero)
        container.addSubview(view)
        container.addSubview(other)
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        view.moveFocus(forward: true)
        XCTAssertTrue(window.firstResponder === view)
        view.scroll(scroll, by: 300)
        view.updateNow()
        let offset = scroll.scrollOffset
        XCTAssertGreaterThan(offset.y, 0)

        view.update(context: LoomUIContext(theme: .dark, localize: { $0 }))
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertEqual(scroll.scrollOffset, offset)

        XCTAssertTrue(window.makeFirstResponder(other))
        view.update(context: LoomUIContext(theme: .light, localize: { $0 }))
        XCTAssertTrue(window.firstResponder === other)
        XCTAssertEqual(scroll.scrollOffset, offset)
    }

    func testFirstTextInputResponderIsTheFirstFieldInDocumentOrder() throws {
        let doc = try LoomCompiler.compile("""
        state a = ""
        state b = ""
        VStack { Text("x"); TextField("first", text: $a); Button("Between") {}.id("between"); TextField("second", text: $b) }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        let field = view.firstTextInputResponder() as? NSTextField
        XCTAssertNotNil(field)
        XCTAssertEqual(field?.placeholderAttributedString?.string, "first")
        view.focus(view.element(id: "between"))
        XCTAssertEqual((view.firstTextInputResponder() as? NSTextField)?.placeholderAttributedString?.string, "second")
    }

    func testAutofocusAndTabSkipDisabledTextInputs() throws {
        let doc = try LoomCompiler.compile("""
        state locked = true
        state name = ""
        state email = ""
        VStack {
            Button("Before") {}.id("before")
            TextField("Name", text: $name).disabled(locked).id("name")
            TextField("Email", text: $email).id("email")
            Button("After") {}.id("after")
        }
        """)
        let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let window = makeWindow(frame: frame, deferred: true)
        defer { window.close() }
        let view = LoomView(document: doc, frame: frame)
        window.contentView = view
        view.updateNow()
        let before = try XCTUnwrap(view.element(id: "before"))
        let after = try XCTUnwrap(view.element(id: "after"))
        let name = try XCTUnwrap(view.element(id: "name"))
        let email = try XCTUnwrap(view.element(id: "email"))
        let emailField = try XCTUnwrap(view.textField(for: email))
        XCTAssertTrue(view.firstTextInputResponder() === emailField)
        view.focus(before)
        view.moveFocus(forward: true)
        XCTAssertTrue(view.focused === email)
        XCTAssertNotNil(emailField.currentEditor())

        view.runtime.set("locked", .bool(false))
        view.updateNow()
        let nameField = try XCTUnwrap(view.textField(for: name))
        XCTAssertTrue(view.firstTextInputResponder() === nameField)
        view.focus(email)
        view.moveFocus(forward: false)
        XCTAssertTrue(view.focused === name)
        XCTAssertNotNil(nameField.currentEditor())

        view.runtime.set("locked", .bool(true))
        view.updateNow()
        view.focus(after)
        view.moveFocus(forward: false)
        XCTAssertTrue(view.focused === email)
    }

    func testScreensWithoutFieldsHaveNoTextInputResponder() throws {
        let doc = try LoomCompiler.compile("""
        state on = false
        VStack { Text("x"); Toggle(isOn: $on); Button("A") { on.toggle() } }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        XCTAssertNil(view.firstTextInputResponder())
    }

    func testHiddenFieldIsSkipped() throws {
        let view = try rendered("""
        state a = ""
        state b = ""
        state show = false
        VStack { if show { TextField("first", text: $a) }; TextField("second", text: $b) }
        """, width: 300, height: 200)
        XCTAssertEqual((view.firstTextInputResponder() as? NSTextField)?.placeholderAttributedString?.string, "second")
        view.runtime.set("show", .bool(true))
        view.updateNow()
        XCTAssertEqual((view.firstTextInputResponder() as? NSTextField)?.placeholderAttributedString?.string, "first")
    }
}
