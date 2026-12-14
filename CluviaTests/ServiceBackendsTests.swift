import Foundation
import KubeKit
import Testing
@testable import Cluvia

struct ServiceBackendsTests {
    static func json(_ text: String) throws -> JSONValue { try JSONValue.parse(Data(text.utf8)) }
    static func slice(_ text: String) throws -> Unstructured { Unstructured(try json(text)) }

    static let service = #"""
    {"spec": {"selector": {"app": "web"},
      "ports": [{"name": "http", "port": 80, "targetPort": "web", "protocol": "TCP"},
                {"name": "metrics", "port": 9090, "targetPort": 9090}]}}
    """#

    @Test func namedTargetPortResolvesToEachEndpointsPortAndKeepsReadiness() throws {
        let slice = try Self.slice(#"""
        {"ports": [{"name": "http", "port": 8080}, {"name": "metrics", "port": 9090}],
         "endpoints": [
           {"addresses": ["10.0.0.1"], "conditions": {"ready": true}, "nodeName": "n1",
            "targetRef": {"kind": "Pod", "name": "web-1", "namespace": "prod"}},
           {"addresses": ["10.0.0.2"], "conditions": {"ready": false, "serving": true, "terminating": true},
            "targetRef": {"kind": "Pod", "name": "web-0", "namespace": "prod"}}]}
        """#)
        let backends = ServiceBackends(service: try Self.json(Self.service), slices: [slice])
        #expect(!backends.selectorless)
        #expect(backends.routes.map(\.title) == ["http 80/TCP → web", "metrics 9090/TCP → 9090"])
        let http = backends.routes[0].endpoints
        #expect(http.map(\.port) == [8080, 8080])
        #expect(http.map(\.state) == ["ready", "terminating"])
        #expect(http.map(\.podName) == ["web-1", "web-0"])
        #expect(http[0].node == "n1")
        #expect(backends.summary == "1 of 2 endpoints ready")
    }

    @Test func zeroReadyIsToldApartFromNoEndpoints() throws {
        let unready = try Self.slice(#"""
        {"ports": [{"name": "http", "port": 8080}],
         "endpoints": [{"addresses": ["10.0.0.3"], "conditions": {"ready": false}, "targetRef": {"kind": "Pod", "name": "web-2"}}]}
        """#)
        #expect(ServiceBackends(service: try Self.json(Self.service), slices: [unready]).summary == "0 of 1 endpoint ready")
        #expect(ServiceBackends(service: try Self.json(Self.service), slices: []).summary == "No endpoints")
    }

    @Test func selectorlessServiceKeepsEndpointsWithoutAPod() throws {
        let service = try Self.json(#"{"spec": {"ports": [{"port": 5432}]}}"#)
        let manual = try Self.slice(#"""
        {"ports": [{"name": "", "port": 5432}], "endpoints": [{"addresses": ["192.168.1.20"]}]}
        """#)
        let backends = ServiceBackends(service: service, slices: [manual])
        #expect(backends.selectorless)
        #expect(backends.routes.map(\.title) == ["5432/TCP → 5432"])
        let endpoint = try #require(backends.routes.first?.endpoints.first)
        #expect(endpoint.address == "192.168.1.20" && endpoint.port == 5432)
        // No readiness condition means ready; no target means no pod, and the endpoint is still listed.
        #expect(endpoint.state == "ready")
        #expect(endpoint.podName == nil && endpoint.targetKind == nil)
    }
}
