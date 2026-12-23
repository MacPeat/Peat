import Foundation
import libzstd

/// macOS tar delegates Zstandard to a command that isn't shipped with macOS.
/// Decode in the staging directory, outside the tree tar will extract.
enum ZstandardArchive {
    static func withTarFile(_ archive: URL, in staging: URL, extract: (URL) throws -> Void) throws {
        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        let header = try input.read(upToCount: 4) ?? Data()
        guard header == Data([0x28, 0xb5, 0x2f, 0xfd]) ||
                ["zst", "zstd", "tzst"].contains(archive.pathExtension.lowercased()) else {
            return try extract(archive)
        }
        try input.seek(toOffset: 0)
        let tar = staging.appending(path: ".\(UUID().uuidString).tar")
        try Data().write(to: tar, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: tar) }
        try decode(input, name: archive.lastPathComponent, to: tar)
        try extract(tar)
    }

    // MetalVulkan streams don't declare a decompressed size. Keep buffers
    // bounded and require a complete final frame before allowing extraction.
    private static func decode(_ input: FileHandle, name: String, to tar: URL) throws {
        guard let stream = ZSTD_createDStream() else { throw PeatError.failed("Cannot open \(name) for decompression.") }
        defer { ZSTD_freeDStream(stream) }
        let file = try FileHandle(forWritingTo: tar)
        defer { try? file.close() }
        func check(_ code: Int) throws {
            if ZSTD_isError(code) != 0 {
                throw PeatError.invalid("\(name): \(String(cString: ZSTD_getErrorName(code)))")
            }
        }
        try check(ZSTD_initDStream(stream))
        var complete = false
        var buffer = Data(count: ZSTD_DStreamOutSize())
        while let chunk = try input.read(upToCount: ZSTD_DStreamInSize()), !chunk.isEmpty {
            try chunk.withUnsafeBytes { bytes in
                var source = ZSTD_inBuffer(src: bytes.baseAddress, size: bytes.count, pos: 0)
                while source.pos < source.size {
                    try Task.checkCancellation()
                    let written = try buffer.withUnsafeMutableBytes { destination in
                        var output = ZSTD_outBuffer(dst: destination.baseAddress, size: destination.count, pos: 0)
                        let code = ZSTD_decompressStream(stream, &output, &source)
                        try check(code)
                        complete = code == 0
                        return output.pos
                    }
                    try file.write(contentsOf: buffer.prefix(written))
                }
            }
        }
        guard complete else { throw PeatError.invalid("Incomplete Zstandard archive: \(name)") }
    }
}
