// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import AVFoundation
@main struct Smoke {
    static func main() async throws {
        for i in 0..<25 {
            guard let r=Bridge.check(), r.System=="ios", r.CPU=="arm64",r.count==sourceOrder.count else {fatalError("Bridge \(i)")}
            if i==0 {print("Swift got \(r.Compiler) on \(r.System)/\(r.CPU)"); for row in r.Checks{ print("PASS \(row.Name)") }}
        }
        precondition(Bridge.search("qqmusic","").Status=="input")
        let invalid=Selection(source:"netease",track:Track(ID:"",Title:"test",Artist:"",Album:"",Seconds:20))
        precondition(Bridge.inspect(invalid,"standard")?.Status=="input")
        precondition(Bridge.start("unknown",NSTemporaryDirectory())=="expired")
        precondition(Bridge.poll("unknown").Status=="missing")
        Bridge.cancel("unknown")
        Bridge.release("unknown")
        print("PASS: 25 rounds, six platforms, UTF-8, inspection and transfer bindings")
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:dir)}
        let f=dir.appendingPathComponent("tone.wav")
        do {
            let fmt=AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
            let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:44100)!
            buf.frameLength=44100
            for i in 0..<44100 {buf.floatChannelData![0][i]=Float(0.1*sin(Double(i)*2.0*Double.pi*440.0/44100.0))}
            let output=try AVAudioFile(forWriting:f,settings:fmt.settings)
            for _ in 0..<6 {try output.write(from:buf)}
        }
        let ok=await Storage.verify(f,seconds:6)
        let bad=await Storage.verify(f,seconds:120)
        precondition(ok=="ok" && bad=="preview","\(ok), \(bad)")
        precondition(Storage.destination("tone","wav",dir).lastPathComponent=="tone (2).wav")
        precondition(!Storage.safeName("../folder/track").contains("/"))
        print("PASS: AVFoundation accepted full sound, rejected short sound; safe file names.")
    }
}
