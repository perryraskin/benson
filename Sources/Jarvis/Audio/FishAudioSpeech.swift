import Foundation

enum FishAudioSpeech {
    private static let endpoint = URL(string: "https://api.fish.audio/v1/tts")!

    static func prewarm() {
        LLMNetworking.prewarm(url: endpoint, session: .shared)
    }

    static let referenceKey = "jarvis.fishAudioReference"

    static let speedKey = "jarvis.fishAudioSpeed"
    static let defaultSpeed = 1.0
    static let speedRange = 0.8...1.3

    private struct Prosody: Encodable {
        let speed: Double
    }

    private struct Payload: Encodable {
        let text: String
        let reference_id: String
        let prosody: Prosody?
        let format = "pcm"
        let sample_rate = 24_000
        let latency = "low"
    }

    private enum RequestError: LocalizedError {
        case missingSettings
        case invalidResponse
        case httpStatus(Int)

        var errorDescription: String? {
            switch self {
            case .missingSettings:
                return "Add a voice ID and API key under Voice Reply."
            case .invalidResponse:
                return "The service returned no audio."
            case .httpStatus(let status):
                return "Speech request failed (HTTP \(status))."
            }
        }
    }

    @MainActor
    static func stream(_ text: String, play: (Data) throws -> Void) async throws {
        let reference = UserDefaults.standard.string(forKey: referenceKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let reference, !reference.isEmpty, let key = KeychainStore.load(.fishAudio) else {
            throw RequestError.missingSettings
        }

        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("s3-pro", forHTTPHeaderField: "model")
        let storedSpeed = UserDefaults.standard.object(forKey: speedKey) as? Double
        let speed = storedSpeed.flatMap { speedRange.contains($0) ? $0 : nil } ?? defaultSpeed
        let prosody = speed == defaultSpeed ? nil : Prosody(speed: speed)
        request.httpBody = try JSONEncoder().encode(Payload(text: text, reference_id: reference, prosody: prosody))
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw RequestError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw RequestError.httpStatus(response.statusCode) }
        guard response.mimeType == "audio/pcm" else { throw RequestError.invalidResponse }

        let chunkSize = DarianTTSPlayer.initialJitterBytes
        var chunk = Data()
        chunk.reserveCapacity(chunkSize)
        var receivedAudio = false
        for try await byte in bytes {
            chunk.append(byte)
            if chunk.count == chunkSize {
                try Task.checkCancellation()
                try play(chunk)
                receivedAudio = true
                chunk.removeAll(keepingCapacity: true)
            }
        }
        try Task.checkCancellation()
        if chunk.count > 1 {
            try play(chunk.prefix(chunk.count - chunk.count % 2))
            receivedAudio = true
        }
        guard receivedAudio else { throw RequestError.invalidResponse }
    }
}
