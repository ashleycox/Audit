import AVFAudio

extension AVAudioEngine {
    func connectForProcessing(_ source: AVAudioNode, to destination: AVAudioNode, format: AVAudioFormat) throws {
        if #available(macOS 27, *) {
            try connectNode(source, to: destination, format: format)
        } else {
            // On older macOS, use the Objective-C shim to report format rejection through the same
            // throwing API as the modern engine.
            var error: NSError?
            if !AUditConnectLegacyAudioNodes(self, source, destination, format, &error) {
                throw error ?? AudioEditError.invalidFormat
            }
        }
    }
}
