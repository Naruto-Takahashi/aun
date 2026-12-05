import AVFoundation
import Foundation

/// 再生と、即時停止。再生し終えたチャンクを数える（会話履歴に残す範囲の判定に使う）。
public final class AudioPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let lock = NSLock()
    private var generation = 0
    private var pending = 0
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!

    public init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    public func start() throws {
        if !engine.isRunning { try engine.start() }
    }

    /// 再生待ちのチャンク数。0 になったら、すべて再生し終えた。
    public var pendingChunks: Int { lock.withLock { pending } }

    /// チャンクを再生キューに積む。`started` は最初のバッファの再生を始めた時、`finished` は再生し終えた時に呼ぶ。
    public func enqueue(samples: [Float], sampleRate: Double, started: (@Sendable () -> Void)? = nil, finished: @escaping @Sendable (Bool) -> Void) {
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let gen = lock.withLock { () -> Int in pending += 1; return generation }
        if !node.isPlaying {
            // 24kHz のバッファをそのまま流せるよう、ノードの接続形式を合わせる
            engine.connect(node, to: engine.mainMixerNode, format: fmt)
            try? start()
            node.play()
            started?()
        }
        node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            let still = self.lock.withLock { () -> Bool in
                self.pending -= 1
                return gen == self.generation
            }
            finished(still)
        }
    }

    /// 再生を止めて、キューを捨てる。
    public func stop() {
        lock.withLock { generation += 1; pending = 0 }
        node.stop()
    }
}
