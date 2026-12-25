import Foundation

public enum FolderContents {
    /// Removes everything in `folder`, and goes on when one file cannot be removed.
    /// - Returns: True only if nothing is left. A folder that does not exist has nothing in it.
    public static func remove(in folder: URL) -> Bool {
        remove(in: folder) { try FileManager.default.removeItem(at: $0) }
    }

    static func remove(in folder: URL, with removeItem: (URL) throws -> Void) -> Bool {
        guard FileManager.default.fileExists(atPath: folder.path) else { return true }
        for file in contents(of: folder) ?? [] { try? removeItem(file) }
        // Looks again, instead of trusting that each removal worked.
        return contents(of: folder)?.isEmpty ?? false
    }

    private static func contents(of folder: URL) -> [URL]? {
        try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }
}
