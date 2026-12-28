import Foundation
#if canImport(AudioToolbox)
import AudioToolbox
#endif

extension UIKitGuest {
    // 'adnc' accepts a pointer-free ARM64 AudioStreamBasicDescription and
    // returns UInt32 channel counts. Other properties may contain pointers.
    func guestAudioFormat(infoOnly:Bool) throws {
        let property = UInt32(truncatingIfNeeded:cpu.x[0])
        let spec = cpu.x[2], sizeOut = cpu.x[3], output = infoOnly ? 0 : cpu.x[4]
        guard property == 0x61646e63 else { cpu.x[0] = 0x70726f70; return } // prop
        guard UInt32(truncatingIfNeeded:cpu.x[1]) == 40 else { cpu.x[0] = 0x21737063; return } // !spc
        guard spec != 0, sizeOut != 0 else { cpu.x[0] = 0xffffffce; return } // paramErr
        let sampleRate = Double(bitPattern:UInt64(truncatingIfNeeded:try cpu.read(spec,8)))
        let fields = try (0..<8).map { UInt32(truncatingIfNeeded:try cpu.read(spec &+ (8+4*$0),4)) }
        guard fields[0] != 0, sampleRate.isFinite, sampleRate >= 0, fields[7] == 0 else {
            cpu.x[0] = 0x21666d74 // !fmt
            return
        }

        #if canImport(AudioToolbox)
        var description = AudioStreamBasicDescription(mSampleRate:sampleRate,mFormatID:fields[0],
            mFormatFlags:fields[1],mBytesPerPacket:fields[2],mFramesPerPacket:fields[3],
            mBytesPerFrame:fields[4],mChannelsPerFrame:fields[5],mBitsPerChannel:fields[6],mReserved:0)
        var size:UInt32 = 0
        let status = AudioFormatGetPropertyInfo(property,40,&description,&size)
        guard status == 0 else { cpu.x[0] = Int(UInt32(bitPattern:status)); return }
        // Size-only calls include GetProperty with a null output buffer.
        // Bound the host allocation by the native result, never a guest capacity.
        guard size <= 4096, size % 4 == 0 else { cpu.x[0] = 0x2173697a; return } // !siz
        if output != 0, size != 0 {
            guard try cpu.read(sizeOut,4) >= Int(size) else { cpu.x[0] = 0x2173697a; return }
            var channels = [UInt32](repeating:0,count:Int(size)/4)
            let result = channels.withUnsafeMutableBytes { bytes in
                AudioFormatGetProperty(property,40,&description,&size,bytes.baseAddress)
            }
            guard result == 0 else { cpu.x[0] = Int(UInt32(bitPattern:result)); return }
            guard size <= channels.count*4, size % 4 == 0 else { cpu.x[0] = 0x2173697a; return }
            for i in 0..<(Int(size)/4) {
                try cpu.write(output &+ (i*4),Int(channels[i]),4)
            }
        }
        try cpu.write(sizeOut,Int(size),4)
        cpu.x[0] = 0
        #else
        // No AudioToolbox decoder is available on the portable interpreter.
        cpu.x[0] = 0x666d743f // kAudioFormatUnsupportedDataFormatError ('fmt?')
        #endif
    }
}
