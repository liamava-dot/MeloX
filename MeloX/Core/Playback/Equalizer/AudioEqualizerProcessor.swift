import AVFoundation
import AudioStreaming

@MainActor
final class AudioEqualizerProcessor {
    private(set) var configuration: AudioEqualizerConfiguration
    private var equalizer: AVAudioUnitEQ?
    private var autoMixEqualizer: AVAudioUnitEQ?

    init(configuration: AudioEqualizerConfiguration) {
        self.configuration = configuration
    }

    // The nodes are prepared with an exclusively owned, unpublished player.
    // They are handed to the main-actor controller only after preparation ends.
    nonisolated struct PreparedNodes {
        let equalizer: AVAudioUnitEQ
        let autoMixEqualizer: AVAudioUnitEQ
    }

    nonisolated static func prepareNodes(
        attachedTo player: AudioStreaming.AudioPlayer,
        configuration: AudioEqualizerConfiguration
    ) -> PreparedNodes {
        let equalizer = AVAudioUnitEQ(numberOfBands: AudioEqualizerBand.count)
        let autoMixEqualizer = AVAudioUnitEQ(numberOfBands: 3)
        for (band, frequency) in zip(equalizer.bands, AudioEqualizerBand.allCases) {
            band.filterType = .parametric
            band.frequency = Float(frequency.centerFrequency)
            band.bandwidth = 1.4
            band.bypass = false
        }
        for (band, frequency) in zip(autoMixEqualizer.bands, [120.0, 1_500, 7_000]) {
            band.filterType = .parametric
            band.frequency = Float(frequency)
            band.bandwidth = 1.4
            band.bypass = false
        }
        equalizer.bypass = !configuration.isEnabled
        equalizer.globalGain = Float(configuration.preamp)
        for (band, gain) in zip(equalizer.bands, configuration.bandGains) {
            band.gain = Float(gain)
        }
        player.attach(nodes: [equalizer, autoMixEqualizer])
        return PreparedNodes(equalizer: equalizer, autoMixEqualizer: autoMixEqualizer)
    }

    func adopt(_ nodes: PreparedNodes, preparedConfiguration: AudioEqualizerConfiguration) {
        equalizer = nodes.equalizer
        autoMixEqualizer = nodes.autoMixEqualizer
        // Settings may have changed while the unpublished graph was being built.
        if configuration != preparedConfiguration {
            update(configuration: configuration)
        }
    }

    func releaseNodes() {
        equalizer = nil
        autoMixEqualizer = nil
    }

    func update(configuration: AudioEqualizerConfiguration) {
        self.configuration = configuration
        equalizer?.bypass = !configuration.isEnabled
        equalizer?.globalGain = Float(configuration.preamp)
        if let equalizer {
            for (band, gain) in zip(equalizer.bands, configuration.bandGains) { band.gain = Float(gain) }
        }
    }

    func setAutoMixGains(low: Float, mid: Float, high: Float) {
        guard let autoMixEqualizer else { return }
        for (band, gain) in zip(autoMixEqualizer.bands, [low, mid, high]) { band.gain = gain }
    }
}
