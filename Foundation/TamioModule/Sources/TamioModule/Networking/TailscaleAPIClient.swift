//
//  TailscaleAPIClient.swift
//  TamioModule
//
//  Lists the devices of a tailnet through the authorized Tailscale API:
//  GET https://api.tailscale.com/api/v2/tailnet/<tailnet>/devices with a
//  bearer token. It only reads the device list — it never changes ACLs and
//  never bypasses Tailscale's own authentication.
//

import Foundation

public protocol TailscaleHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTailscaleTransport: TailscaleHTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TailscaleAPIError.invalidResponse }
        return (data, http)
    }
}

public struct TailscaleAPIClient: Sendable {
    public let token: String
    public let tailnet: String
    private let transport: any TailscaleHTTPTransport

    public init(token: String, tailnet: String = "-", transport: any TailscaleHTTPTransport = URLSessionTailscaleTransport()) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tailnet = tailnet
        self.transport = transport
    }

    public func listDevicesURL() -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let safeTailnet = tailnet.addingPercentEncoding(withAllowedCharacters: allowed) ?? "-"
        return URL(string: "https://api.tailscale.com/api/v2/tailnet/\(safeTailnet)/devices")
    }

    public func listDevices() async throws -> [TailscaleDevice] {
        guard !token.isEmpty else { throw TailscaleAPIError.unauthorized }
        guard let url = listDevicesURL() else { throw TailscaleAPIError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as TailscaleAPIError {
            throw error
        } catch {
            throw TailscaleAPIError.transport(error.localizedDescription)
        }
        switch response.statusCode {
        case 200 ... 299:
            return try TailscaleDeviceParser.parse(data)
        case 401:
            throw TailscaleAPIError.unauthorized
        case 403:
            throw TailscaleAPIError.forbidden
        default:
            throw TailscaleAPIError.http(response.statusCode)
        }
    }
}
