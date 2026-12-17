import Foundation

// A development wallet is deliberately confined to the two loopback endpoints.
public struct WalletNetwork: Sendable {
  public init() {}

  public func checkSponsor() async throws {
    struct Offer: Decodable, Sendable {
      let network, genesis, reference, sponsorship: String
      let budget, fee, max_names, expires_at, member_slots, member_seal_amount: Int
    }
    let active: Offer = try await call("offer")
    guard active.network == LabHash.network, active.genesis == LabHash.genesis,
      active.reference == walletReference, active.member_slots == CircleRoster.capacity,
      active.member_seal_amount == CircleRoster.amount,
      active.budget == NameKey.budget, active.fee == NameKey.fee,
      active.sponsorship == "registration-only",
      active.max_names >= 2, active.expires_at > Int(Date().timeIntervalSince1970)
    else { throw LabError.wrongSource }
  }

  public func leases(for home: Household, from site: Site = .ge) async throws -> [String: Lease] {
    let names = [home.ownerName] + (home.petName.map { [$0] } ?? [])
    return try await call("status", site: site, body: JSONEncoder().encode(["names": names]))
  }

  func call<Response: Decodable & Sendable>(
    _ route: String, site: Site = .ge, body: Data? = nil, proof: Note? = nil
  ) async throws -> Response {
    guard route.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter || "-_/".contains($0)) }),
      let url = URL(string: "http://127.0.0.1:\(site.port)/staya/v1/lab/\(route)")
    else {
      throw LabError.malformed
    }
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
    if let body {
      request.httpMethod = "POST"
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue("regtest", forHTTPHeaderField: "X-Staya-Lab")
      if let proof {
        request.setValue(
          "Nostr " + (try JSONEncoder().encode(proof)).base64EncodedString(),
          forHTTPHeaderField: "Authorization")
      }
    }
    let (data, res) = try await LoopbackTransport.http.data(for: request)
    guard let http = res as? HTTPURLResponse, http.url == url,
      http.value(forHTTPHeaderField: "X-Staya-Lab") == "synthetic"
    else { throw LabError.wrongSource }
    if http.statusCode != 200 {
      let code =
        (try? JSONDecoder().decode([String: String].self, from: data))?["code"]
        ?? "HTTP \(http.statusCode)"
      if http.statusCode == 503 { throw IdentityError.unavailable(code) }
      throw IdentityError.invalid(code)
    }
    return try JSONDecoder().decode(Response.self, from: data)
  }

  func fund(_ request: FundingRequest) async throws -> FundingReply {
    if let payment = request.holder {
      guard payment.split != nil else { throw IdentityError.invalid("DEPOSIT_REQUIRED") }
      return try await call("holder-funding", body: JSONEncoder().encode(request))
    }
    return try await call("fund", body: JSONEncoder().encode(request))
  }

  func send(_ batch: Batch) async throws -> Published {
    try await call("publish", body: JSONEncoder().encode(batch))
  }

  public func sync() async throws -> Bool {
    let usable: [String: Bool] = try await call("sync", body: Data("{}".utf8))
    return usable["mirrored"] == true
  }
}

public struct Lease: Codable, Sendable {
  public let txid: String
  public let expires_in: Int
  public let height: Int
}

extension Household {
  public func applying(_ leases: [String: Lease]) throws -> Self {
    guard !awaitingReceipt else { throw IdentityError.conflict }
    var next = self
    try next.owner.observe(leases[owner.name]?.txid)
    if let pet { try next.pet?.observe(leases[pet.name]?.txid) }
    return next
  }
}
