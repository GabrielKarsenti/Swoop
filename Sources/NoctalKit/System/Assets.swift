import Foundation

/// The files Noctal brings along: the usage dashboard, the readers of the chats and the script that gives sleep back.
enum Assets {
    static let folder = Bundle.main.resourceURL?.appending(path: "Noctal", directoryHint: .isDirectory)

    static func file(_ name: String) -> URL? {
        guard let file = folder?.appending(path: name), FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }
}
