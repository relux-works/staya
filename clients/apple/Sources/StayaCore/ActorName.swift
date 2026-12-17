import Foundation

// Bare input retains the original per-kind mapping. An explicitly qualified
// handle is one exact on-chain name. Its signed profile determines its kind.
enum ActorName: String {
  case person = "id/staya-u-"
  case pet = "id/staya-p-"
  case organization = "id/staya-o-"

  func registered(_ input: String) -> String? {
    let explicit = input.hasPrefix("staya/")
    let slug = explicit ? String(input.dropFirst("staya/".count)) : input
    guard slug.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,23}/) != nil else { return nil }
    return explicit ? input : rawValue + slug
  }

  func handle(_ name: String) -> String? {
    let candidate = name.hasPrefix(rawValue) ? String(name.dropFirst(rawValue.count)) : name
    guard registered(candidate) == name else { return nil }
    return candidate
  }

  func requireHandle(_ name: String) throws -> String {
    guard let value = handle(name) else { throw LabError.denied }
    return value
  }
}

extension Household {
  public func matchesPersonHandle(_ handle: String) -> Bool {
    !isOrganization && ActorName.person.registered(handle) == ownerName
  }
}
