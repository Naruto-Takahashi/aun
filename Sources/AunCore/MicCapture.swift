import AVFoundation
import Foundation

/// マイクを録り、指定の形式に変換して渡す。
public final class MicCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var running = false

    public init() {}

    public static func authorize() async -> Bool {
        guard AVCaptureDevice.default(for: .audio) != nil else { return false }       // マイクがない Mac（Mac mini など）
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    public func start(outputFormat: AVAudioFormat, handler: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        let input = engine.inputNode
        let inFmt = input.outputFormat(forBus: 0)
        let conv = AVAudioConverter(from: inFmt, to: outputFormat)
        converter = conv
        input.installTap(onBus: 0, bufferSize: 1024, format: inFmt) { buf, _ in
            guard let conv else { return }
            let ratio = outputFormat.sampleRate / inFmt.sampleRate
            guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(Double(buf.frameLength) * ratio) + 16) else { return }
            var given = false
            var err: NSError?
            conv.convert(to: out, error: &err) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true; status.pointee = .haveData; return buf
            }
            if err == nil, out.frameLength > 0 { handler(out) }
        }
        engine.prepare()
        try engine.start()
        running = true
    }

    public func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }
}

/// ファイルを「マイク入力」として流す（動作確認用）。
public func convertFile(_ url: URL, to outputFormat: AVAudioFormat) throws -> [AVAudioPCMBuffer] {
    let file = try AVAudioFile(forReading: url)
    guard let conv = AVAudioConverter(from: file.processingFormat, to: outputFormat) else { return [] }
    var out: [AVAudioPCMBuffer] = []
    let chunk: AVAudioFrameCount = 4096
    while file.framePosition < file.length {
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { break }
        try file.read(into: inBuf, frameCount: chunk)
        let cap = AVAudioFrameCount(Double(inBuf.frameLength) * outputFormat.sampleRate / file.processingFormat.sampleRate) + 16
        guard let o = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: cap) else { break }
        var given = false
        var err: NSError?
        conv.convert(to: o, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return inBuf
        }
        if o.frameLength > 0 { out.append(o) }
    }
    return out
}
