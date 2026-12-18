//
//  SnippetTemplateTests.swift
//  TamioModuleTests
//
//  `{{param}}` / `{{param:default}}` placeholders: parsing, shell-quoted
//  rendering, and the snippet pin flag decoding from older saved data.
//

import XCTest
@testable import TamioModule

final class SnippetTemplateTests: XCTestCase {
    func testParametersAreUniqueAndInOrder() {
        let code = "ssh {{user}}@{{host}} -p {{port:22}} && echo {{user}}"
        let parameters = SnippetTemplate.parameters(in: code)
        XCTAssertEqual(parameters.map(\.name), ["user", "host", "port"])
        XCTAssertNil(parameters[0].defaultValue)
        XCTAssertEqual(parameters[2].defaultValue, "22")
        XCTAssertTrue(SnippetTemplate.hasParameters(code))
        XCTAssertFalse(SnippetTemplate.hasParameters("uptime"))
    }

    func testDefaultsMayContainColonsAndSpaces() {
        let parameters = SnippetTemplate.parameters(in: "curl --resolve {{host:example.com:443}} {{url: https://example.com }}")
        XCTAssertEqual(parameters.map(\.name), ["host", "url"])
        XCTAssertEqual(parameters[0].defaultValue, "example.com:443")
        XCTAssertEqual(parameters[1].defaultValue, "https://example.com")
    }

    func testMalformedPlaceholdersAreLeftAlone() {
        XCTAssertTrue(SnippetTemplate.parameters(in: "echo {{}} {{1bad}} {{a b}} {{").isEmpty)
        XCTAssertEqual(SnippetTemplate.render("echo {{1bad}}", values: ["1bad": "x"]), "echo {{1bad}}")
    }

    func testRenderSubstitutesAndShellQuotesValues() {
        let code = "ssh {{user}}@{{host}} -p {{port:22}}"
        let rendered = SnippetTemplate.render(code, values: ["user": "root", "host": "example.com"])
        XCTAssertEqual(rendered, "ssh 'root'@'example.com' -p '22'")
        // A value that tries to add a command stays one shell word.
        let injected = SnippetTemplate.render(code, values: ["user": "root; rm -rf /", "host": "h"])
        XCTAssertTrue(injected.contains("'root; rm -rf /'"), injected)
        XCTAssertTrue(injected.contains("'\\''") == false || injected.contains("root; rm -rf /"))
        let quoted = SnippetTemplate.render("echo {{word}}", values: ["word": "it's"])
        XCTAssertEqual(quoted, "echo 'it'\\''s'")
        // Raw substitution is available when the template itself quotes.
        XCTAssertEqual(SnippetTemplate.render("echo \"{{word}}\"", values: ["word": "hi there"], escape: false), "echo \"hi there\"")
    }

    func testMissingValuesKeepThePlaceholderAndAreReported() {
        let code = "ssh {{user}}@{{host}} -p {{port:22}}"
        XCTAssertEqual(SnippetTemplate.render(code, values: ["user": "root"]), "ssh 'root'@{{host}} -p '22'")
        XCTAssertEqual(SnippetTemplate.missingNames(in: code, values: ["user": "root"]), ["host"])
        XCTAssertTrue(SnippetTemplate.missingNames(in: code, values: ["user": "root", "host": "h"]).isEmpty)
    }

    func testSnippetExposesItsParameters() {
        var snippet = RDSnippet()
        snippet.code = "systemctl restart {{service:nginx}}"
        XCTAssertEqual(snippet.parameters.map(\.name), ["service"])
        XCTAssertEqual(snippet.rendered(with: [:]), "systemctl restart 'nginx'")
    }

    func testPinnedFlagDecodesFromOlderSavedSnippets() throws {
        // Before `isPinned` existed the JSON had no such key.
        let legacy = #"{"id":"11111111-1111-1111-1111-111111111111","name":"Uptime","group":"ops","code":"uptime","comment":"","attachment":{}}"#
        let decoded = try JSONDecoder().decode(RDSnippet.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.name, "Uptime")
        XCTAssertFalse(decoded.isPinned)

        var pinned = decoded
        pinned.isPinned = true
        let again = try JSONDecoder().decode(RDSnippet.self, from: JSONEncoder().encode(pinned))
        XCTAssertTrue(again.isPinned)
        XCTAssertEqual(again.code, "uptime")
    }
}
