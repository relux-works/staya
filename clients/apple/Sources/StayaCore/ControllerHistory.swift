import Foundation

// This pilot supports genesis and the complete SPEC-03 row 7b only. The
// operator additionally checks which records the full nodes actually selected.
struct ControllerStep: Codable, Sendable {
  static func verifyPath(_ path: [ControllerStep], actor: String, epoch: Int) throws {
    guard epoch > 0, epoch == path.count else { throw LabError.signature }
    try path[0].genesis(actor: actor)
    for (previous, next) in zip(path, path.dropFirst()) { try next.verify(after: previous) }
  }

  let controller: Wire
  let roles: Wire
  let detached: Wire?

  init(_ record: Publication) {
    controller = record.controller
    roles = record.roles
    detached = record.detached
  }

  var payload: Wire { get throws { try controller.field("payload") } }

  func checkFields(actor: String, epoch: Int) throws {
    let p = try payload
    guard p["type"] == "seallink-controller-record/2", p["actor_id"]?.string == actor,
      p["network"]?.string == LabHash.network, p["genesis"]?.string == LabHash.genesis,
      p["controller_epoch"]?.integer == epoch, p["terminated"] == nil,
      let role = roles["manifest"]?.string, roles == ["manifest": .text(role)],
      try roles.id() == p["role_policies_sha256"]?.string,
      let active = p["controller_policy_sha256"]?.string,
      let recovery = p["recovery_policy_sha256"]?.string,
      Set([active, role, recovery]).count == 3
    else { throw LabError.signature }
  }

  func genesis(actor: String) throws {
    try checkFields(actor: actor, epoch: 1)
    let cr = try payload
    let keys = [
      "network", "genesis", "created_at", "genesis_nonce", "controller_policy_sha256",
      "recovery_policy_sha256",
    ]
    var preimage = [String: Wire]()
    for k in keys { preimage[k] = try cr.field(k) }
    guard cr["prev_ctrl_id"] == nil, detached == nil,
      LabHash.tag("seallink-actor-id/2", try Wire.object(preimage).bytes()).hex == actor,
      let ctrl = cr["controller_policy_sha256"]?.string
    else { throw LabError.signature }
    try MLSigner.verify(controller, expected: ctrl)
  }

  func checkSuccessor(to old: ControllerStep) throws {
    let a = try old.payload
    let b = try payload
    guard let actor = a["actor_id"]?.string, let epoch = a["controller_epoch"]?.integer,
      epoch < (1 << 53) - 1
    else { throw LabError.signature }
    try checkFields(actor: actor, epoch: epoch + 1)
    guard b["prev_ctrl_id"]?.string == (try a.id()), a["created_at"] == b["created_at"],
      a["genesis_nonce"] == b["genesis_nonce"],
      Set(
        [
          a["controller_policy_sha256"], a["recovery_policy_sha256"], old.roles["manifest"],
          b["controller_policy_sha256"], b["recovery_policy_sha256"], roles["manifest"],
        ].compactMap { $0?.string }
      ).count == 6
    else { throw LabError.signature }
  }

  func verify(after previous: ControllerStep) throws {
    try checkSuccessor(to: previous)
    let prior = try previous.payload
    let target = try payload
    guard let old = prior["controller_policy_sha256"]?.string,
      let cold = prior["recovery_policy_sha256"]?.string,
      let successor = target["controller_policy_sha256"]?.string,
      case .object(let attestations) = detached, attestations.count == 2
    else { throw LabError.signature }
    try MLSigner.verify(controller, expected: old)
    for (key, expected) in [("recovery_consent", cold), ("successor_acceptance", successor)] {
      guard let proof = attestations[key], case .object(let fields) = proof,
        Set(fields.keys) == ["policy", "sigs"]
      else { throw LabError.signature }
      try MLSigner.verify(proof.adding(["payload": target]), expected: expected)
    }
  }
}

extension Wire {
  func detachedSignature() throws -> Wire {
    ["policy": try field("policy"), "sigs": try field("sigs")]
  }
}
