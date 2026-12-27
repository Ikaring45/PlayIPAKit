import Foundation
#if canImport(CryptoKit)
import CryptoKit
#elseif os(Windows)
import typealias WinSDK.BCRYPT_ALG_HANDLE
import func WinSDK.BCryptOpenAlgorithmProvider
import func WinSDK.BCryptHash
import func WinSDK.BCryptCloseAlgorithmProvider
#endif

extension UIKitGuest {
    func guestSHA256(input:Int,count:Int,output:Int) throws {
        guard (0...min(4<<20,cpu.remainingTransfer)).contains(count), output != 0,
              count == 0 || input != 0 else { throw Stop("SHA-256 の入出力範囲が不正です") }
        cpu.remainingTransfer -= count
        let bytes = try (0..<count).map { UInt8(try cpu.read(input &+ $0,1)) }
        let digest = try Self.digestSHA256(bytes)
        for (i,byte) in digest.enumerated() { try cpu.write(output &+ i,Int(byte),1) }
        cpu.x[0] = output
    }

    private static func digestSHA256(_ bytes:[UInt8]) throws -> [UInt8] {
        #if canImport(CryptoKit)
        return Array(SHA256.hash(data:Data(bytes)))
        #elseif os(Windows)
        var provider:BCRYPT_ALG_HANDLE?
        let name = Array("SHA256".utf16) + [UInt16(0)]
        guard BCryptOpenAlgorithmProvider(&provider,name,nil,0) >= 0, let provider else {
            throw Stop("SHA-256 を初期化できません")
        }
        defer { _ = BCryptCloseAlgorithmProvider(provider,0) }
        var source = bytes, output = [UInt8](repeating:0,count:32)
        guard BCryptHash(provider,nil,0,&source,UInt32(bytes.count),&output,32) >= 0 else {
            throw Stop("SHA-256 の計算が失敗しました")
        }
        return output
        #else
        throw Stop("SHA-256 ライブラリがありません")
        #endif
    }
}
