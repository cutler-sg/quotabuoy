import Foundation

enum AccountAlias {
  static func valid(_ name: String) -> Bool {
    (1...20).contains(name.count) && name.utf8.count <= 80
      && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
      && name.unicodeScalars.allSatisfy {
        CharacterSet.alphanumerics.contains($0) || " -_".unicodeScalars.contains($0)
      }
  }
}
