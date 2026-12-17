import Foundation
import FluidAudio

// Read one headerless mono Float32 LE window per request, keeping Core ML warm.
let models = try await AsrModels.downloadAndLoad(version: .v3)
let manager = AsrManager()
try await manager.loadModels(models)
let input = FileHandle.standardInput
func readExactly(_ size: Int) throws -> Data {
    var buffer = Data()
    while buffer.count < size {
        guard let next = try input.read(upToCount: size - buffer.count) else { break }
        buffer.append(next)
    }
    return buffer
}
while true {
    let header = try readExactly(4)
    if header.isEmpty { break }
    guard header.count == 4 else { throw CocoaError(.fileReadCorruptFile) }
    let count = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
    guard count > 0, count <= 16000 * 30 else { throw CocoaError(.fileReadCorruptFile) }
    let bytes = try readExactly(count * 4)
    guard bytes.count == count * 4 else { throw CocoaError(.fileReadCorruptFile) }
    var audio = [Float](repeating: 0, count: max(count, 16000))
    _ = audio.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
    var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
    let result = try await manager.transcribe(audio, decoderState: &state)
    let words = buildWordTimings(from: result.tokenTimings ?? [])
    var line = Data("WORDS ".utf8)
    line.append(try JSONEncoder().encode(words))
    line.append(10)
    try FileHandle.standardOutput.write(contentsOf: line)
}
