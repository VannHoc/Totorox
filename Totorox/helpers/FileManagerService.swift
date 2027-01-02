import Foundation

enum FileManagerOperationError: Error, Equatable, LocalizedError {
    case invalidName
    case nameTooLong

    var errorDescription: String? {
        switch self {
        case .invalidName: return AppLanguage.current.text("error.filemanager.invalid_name")
        case .nameTooLong: return AppLanguage.current.text("error.filemanager.name_too_long")
        }
    }
}

enum FileManagerService {
    private static let maximumNameByteCount = 255

    static func validatedName(_ rawName: String) throws -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              name != ".",
              name != "..",
              !name.contains("/"),
              !name.contains("\\"),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw FileManagerOperationError.invalidName
        }
        guard name.lengthOfBytes(using: .utf8) <= maximumNameByteCount else {
            throw FileManagerOperationError.nameTooLong
        }
        return name
    }
}
