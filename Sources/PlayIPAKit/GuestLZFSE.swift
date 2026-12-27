import Foundation
#if canImport(Compression)
import Compression
#elseif canImport(CLZFSE)
import CLZFSE
#endif

// Only expand into a bounded buffer sized for the expected bitmap plane.
// The extra byte distinguishes a full output from a truncated longer stream.
func guestLZFSE(_ data:Data,expected:Int) -> Data? {
    guard (1...16<<20).contains(expected), !data.isEmpty, data.count <= 24 << 20 else { return nil }
    #if canImport(Compression) || canImport(CLZFSE)
    var buffer = Data(count:expected+1)
    let count = buffer.withUnsafeMutableBytes { (dest:UnsafeMutableRawBufferPointer) -> Int in
        data.withUnsafeBytes { (source:UnsafeRawBufferPointer) -> Int in
            guard let dst = dest.bindMemory(to:UInt8.self).baseAddress,
                  let src = source.bindMemory(to:UInt8.self).baseAddress else { return 0 }
            #if canImport(Compression)
            return compression_decode_buffer(dst,dest.count,src,source.count,nil,COMPRESSION_LZFSE)
            #else
            return lzfse_decode_buffer(dst,dest.count,src,source.count,nil)
            #endif
        }
    }
    guard count == expected else { return nil }
    buffer.removeLast()
    return buffer
    #else
    return nil
    #endif
}
