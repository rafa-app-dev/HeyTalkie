//
//  AudioRecorder.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/14/26.
//

import Combine
import Foundation
import AVFoundation
 
class AudioRecorder: NSObject, ObservableObject {
    var audioRecorder:      AVAudioRecorder?
    var lastRecordedFileURL: URL?
    private var recordingStartTime: Date?
 
    @Published var isRecording = false
 
    func startRecording() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default)
            try session.setActive(true)
 
            let path = FileManager.default.temporaryDirectory
                .appendingPathComponent("temp_voice.m4a")
 
            let settings: [String: Any] = [
                AVFormatIDKey:            Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey:          12000,
                AVNumberOfChannelsKey:    1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
 
            audioRecorder = try AVAudioRecorder(url: path, settings: settings)
            audioRecorder?.prepareToRecord()
            audioRecorder?.record()
 
            lastRecordedFileURL = path
            recordingStartTime  = Date()
            isRecording         = true
            print("Recording started at: \(path)")
        } catch {
            print("Recording failed to start: \(error.localizedDescription)")
        }
    }
 
    /// Returns the recorded file URL and duration in seconds.
    func stopRecording() -> (url: URL, duration: TimeInterval)? {
        audioRecorder?.stop()
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false)
        print("Recording stopped.")
 
        guard let url = lastRecordedFileURL else { return nil }
        let duration = recordingStartTime.map { Date().timeIntervalSince($0) } ?? 0
        recordingStartTime = nil
        return (url, duration)
    }
}
 
