import Foundation

/// aun が取得したファイル（声、LLM のモデルなど）の置き場。
public enum AppPaths {
    /// `~/Library/Application Support/aun`
    public static var support: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/aun")
    }
    public static var voicevox: URL { support.appendingPathComponent("voicevox_core") }
    public static var downloads: URL { support.appendingPathComponent("downloads") }
}
