import Testing
import Foundation
@testable import AunCore

@Suite struct VoicevoxInstallerTests {
    /// 本物のダウンローダーの代わり: 同意の問いを出し、y なら、ファイルを置いて終わる。
    private func fakeDownloader(in dir: URL) throws -> URL {
        let sh = dir.appendingPathComponent("fake-downloader.sh")
        let script = """
        #!/bin/sh
        out=""; while [ $# -gt 0 ]; do if [ "$1" = "-o" ]; then out="$2"; fi; shift; done
        echo "## 利用規約"
        echo "この声は、クレジットを書けば使えます。"
        printf "[y,n,r] : "
        read ans
        if [ "$ans" != "y" ]; then exit 1; fi
        mkdir -p "$out/c_api/lib" "$out/models/vvms"
        : > "$out/c_api/lib/libvoicevox_core.dylib"
        : > "$out/models/vvms/8.vvm"
        echo "完了"
        """
        try script.write(to: sh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sh.path)
        return sh
    }
    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("aun-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func installs_only_after_consent_and_shows_the_terms() async throws {
        let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let root = d.appendingPathComponent("voicevox_core")
        let inst = VoicevoxInstaller(root: root, downloader: try fakeDownloader(in: d))
        let seen = Box()
        try await inst.install(consent: { terms in seen.set(terms); return true }, progress: { _ in })
        #expect(seen.value.contains("クレジットを書けば"))
        #expect(VoicevoxInstaller.isInstalled(root: root))
    }

    @Test func nothing_is_installed_when_the_terms_are_declined() async throws {
        let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let root = d.appendingPathComponent("voicevox_core")
        let inst = VoicevoxInstaller(root: root, downloader: try fakeDownloader(in: d))
        await #expect(throws: VoicevoxInstaller.Failure.self) {
            try await inst.install(consent: { _ in false }, progress: { _ in })
        }
        #expect(!VoicevoxInstaller.isInstalled(root: root))
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

private final class Box: @unchecked Sendable {
    private let l = NSLock(); private var s = ""
    func set(_ v: String) { l.lock(); s = v; l.unlock() }
    var value: String { l.lock(); defer { l.unlock() }; return s }
}
