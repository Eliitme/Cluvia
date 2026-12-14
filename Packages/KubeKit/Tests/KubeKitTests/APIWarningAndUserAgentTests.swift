import Foundation
import Testing
@testable import KubeKit

struct APIWarningAndUserAgentTests {
    /// The text Pod Security Admission sends in `warn` mode: commas and escaped quotes inside the quoted text.
    static let podSecurity = #"299 - "would violate PodSecurity \"restricted:latest\": host namespaces (hostNetwork=true), privileged (container \"c\" must not set securityContext.privileged=true)""#

    @Test func parsesPodSecurityWarningWithCommasAndEscapedQuotes() {
        let warnings = APIWarning.parse(Self.podSecurity)
        #expect(warnings == [APIWarning(
            code: 299, agent: "-",
            text: #"would violate PodSecurity "restricted:latest": host namespaces (hostNetwork=true), privileged (container "c" must not set securityContext.privileged=true)"#
        )])
    }

    @Test func parsesRepeatedHeadersJoinedByURLSession() {
        let joined = Self.podSecurity + #", 299 - "apps/v1beta1 Deployment is deprecated", 299 - "apps/v1beta1 Deployment is deprecated""#
        let warnings = APIWarning.parse(joined)
        #expect(warnings.map(\.text).count == 2, "duplicates are dropped")
        #expect(warnings.last?.text == "apps/v1beta1 Deployment is deprecated")
    }

    @Test func skipsWarnDateAndKeepsWarningsBeforeMalformedInput() {
        let dated = #"299 api.example "first" "Sat, 25 Aug 2012 23:34:45 GMT", 299 - "second""#
        #expect(APIWarning.parse(dated).map(\.text) == ["first", "second"])
        #expect(APIWarning.parse(#"299 - "kept", oops "#).map(\.text) == ["kept"])
        #expect(APIWarning.parse(#"299 - "unterminated"#).isEmpty)
        #expect(APIWarning.parse("").isEmpty)
    }

    @Test func readsWarningsFromResponseHeaders() throws {
        let response = try #require(HTTPURLResponse(
            url: URL(string: "https://h")!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Warning": Self.podSecurity]
        ))
        #expect(response.apiWarnings.count == 1)
        #expect(try #require(HTTPURLResponse(url: URL(string: "https://h")!, statusCode: 200, httpVersion: nil, headerFields: nil))
            .apiWarnings.isEmpty)
    }

    @Test func repairsUTF8TextDecodedAsLatin1() throws {
        let text = #"299 - "Không được chạy privileged""#
        let mangled = try #require(String(data: Data(text.utf8), encoding: .isoLatin1))
        #expect(HTTPURLResponse.utf8Repaired(mangled) == text)
        #expect(HTTPURLResponse.utf8Repaired(text) == text, "proper Unicode is left alone")
        #expect(HTTPURLResponse.utf8Repaired("café") == "café", "Latin-1 bytes that are not UTF-8 are left alone")
    }

    @Test func userAgentNamesVersionSystemAndArchitecture() {
        let system = OperatingSystemVersion(majorVersion: 15, minorVersion: 2, patchVersion: 0)
        #expect(UserAgent.make(version: "0.4.0", system: system, architecture: "arm64") == "Cluvia/0.4.0 (macOS 15.2.0; arm64)")
        #expect(UserAgent.make(version: nil, system: system, architecture: "x86_64") == "Cluvia (macOS 15.2.0; x86_64)")
        #expect(UserAgent.make(version: "", system: system, architecture: "arm64") == "Cluvia (macOS 15.2.0; arm64)")
        #expect(UserAgent.make(version: "1.0\nX-Injected: 1", system: system, architecture: "arm64") == "Cluvia")
        #expect(UserAgent.make(version: "1.0-β", system: system, architecture: "arm64") == "Cluvia")
    }
}
