import Foundation
import zlib

/// Minimal gzip inflate, used to read the bundled puzzle library.
///
/// `NSData`'s `decompressed(using:)` handles zlib and raw deflate but not the
/// gzip container, so the gzip header is skipped by hand and the deflate stream
/// handed to `Compression`'s zlib path via zlib itself.
enum Gzip {
    enum Error: Swift.Error, LocalizedError {
        case notGzip
        case corrupt(Int32)

        var errorDescription: String? {
            switch self {
            case .notGzip:        return "Not a gzip file."
            case .corrupt(let c): return "Corrupt gzip data (zlib error \(c))."
            }
        }
    }

    /// Inflates gzip-compressed `data`.
    static func inflate(_ data: Data) throws -> Data {
        guard data.count > 18, data[data.startIndex] == 0x1f, data[data.startIndex + 1] == 0x8b else {
            throw Error.notGzip
        }

        var stream = z_stream()
        // 15 window bits + 32 tells zlib to detect and consume the gzip header,
        // which is why the container does not need unwrapping here.
        var status = inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw Error.corrupt(status) }
        defer { inflateEnd(&stream) }

        // The bundle is ~690KB raw; starting near that size avoids repeated
        // growth without over-allocating badly if the file changes.
        var out = Data()
        let chunkSize = 256 * 1024
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress!)
            stream.avail_in = uInt(data.count)

            repeat {
                status = chunk.withUnsafeMutableBufferPointer { buf -> Int32 in
                    stream.next_out = buf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return zlib.inflate(&stream, Z_NO_FLUSH)
                }
                guard status == Z_OK || status == Z_STREAM_END else {
                    throw Error.corrupt(status)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 { out.append(contentsOf: chunk[0..<produced]) }
            } while status != Z_STREAM_END
        }

        return out
    }
}
