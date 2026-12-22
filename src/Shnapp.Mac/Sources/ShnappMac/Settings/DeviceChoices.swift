import AVFoundation
import Foundation

/// A camera or microphone offered in Settings. `id` is AVFoundation's unique ID, which settings.json stores.
struct DeviceChoice: Identifiable, Hashable {
    let id: String
    let name: String
}

enum DeviceChoices {
    static func cameras() -> [DeviceChoice] {
        sorted(CameraDiscovery.devices().map { DeviceChoice(id: $0.uniqueID, name: $0.localizedName) })
    }

    static func microphones() -> [DeviceChoice] {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        return sorted(devices.map { DeviceChoice(id: $0.uniqueID, name: $0.localizedName) })
    }

    private static func sorted(_ choices: [DeviceChoice]) -> [DeviceChoice] {
        choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
