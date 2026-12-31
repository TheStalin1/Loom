import CLoomHost
import Foundation
import HostInput
import PlatformLinux
import PlatformServices

final class HostFiles {
    private static let folders = dataFolders().joined(separator: "\n")

    static func dataFolders(_ environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [String] {
        let user = environment["XDG_DATA_HOME"] ?? ""
        let shared = (environment["XDG_DATA_DIRS"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        return [user.hasPrefix("/") ? user : home + "/.local/share"] + (shared.isEmpty ? ["/usr/local/share", "/usr/share"] : shared)
    }

    static func answer(_ length: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: length)
        return loom_file_picture_copy(&bytes, length) ? bytes : []
    }

    static func mimeType(forFileName name: String) -> String? {
        let type = answer(loom_file_type(name, folders))
        return type.isEmpty ? nil : String(decoding: type, as: UTF8.self)
    }

    static func icon(named name: String, pixels: Int) -> PlatformImage? {
        read(loom_file_icon(name, UInt32(clamping: pixels), folders, NSHomeDirectory()))?.image
    }

    static func picture(at path: String, pixels: Int) -> LinuxThumbnailPicture? {
        read(loom_file_picture(path, UInt32(clamping: pixels)))
    }

    private static func read(_ picture: LoomFilePicture) -> LinuxThumbnailPicture? {
        let count = Int(picture.width) * Int(picture.height) * 4
        var bytes = [UInt8](repeating: 0, count: count + Int(picture.uri) + Int(picture.modified))
        guard count > 0, loom_file_picture_copy(&bytes, bytes.count) else { return nil }
        let text = { (range: Range<Int>) in range.isEmpty ? nil : String(decoding: bytes[range], as: UTF8.self) }
        let uri = count..<(count + Int(picture.uri))
        return PlatformImage(width: Int(picture.width), height: Int(picture.height), pixels: PlatformPixels(premultipliedRGBA: Data(bytes[..<count]))).map {
            LinuxThumbnailPicture(image: $0, uri: text(uri), modificationTime: text(uri.upperBound..<bytes.count))
        }
    }
}

final class HostThumbnails {
    private static let waiting = HostReplies<Void>()

    static func create(_ request: LinuxThumbnailRequest, finished: @escaping () -> Void) -> PlatformObservation {
        create(uri: request.uri, mimeType: request.mimeType, flavor: request.flavor.rawValue, waiting: waiting, queue: {
            loom_thumbnails_queue($0, $1, $2, $3) { HostThumbnails.waiting.answer($0, ()) }
        }, cancel: loom_thumbnails_cancel, finished: finished)
    }

    static func create(
        uri: String, mimeType: String, flavor: String,
        waiting: HostReplies<Void>,
        queue: (UInt32, String, String, String) -> Void,
        cancel: @escaping (UInt32) -> Void,
        finished: @escaping () -> Void
    ) -> PlatformObservation {
        let id = waiting.add { finished() }
        queue(id, uri, mimeType, flavor)
        return PlatformBlockObservation {
            if waiting.remove(id) != nil { cancel(id) }
        }
    }
}

final class HostFileBus: LinuxFileIconBus, LinuxThumbnailBus {
    static let shared = HostFileBus()

    func openURI(_ uri: String) -> Bool { false }
    func openFile(_ path: String) -> Bool { false }
    func showItems(_ uris: [String]) -> Bool { false }
    func openDirectory(containing path: String) {}
    func mimeType(forFileName name: String) -> String? { HostFiles.mimeType(forFileName: name) }
    func icons(named name: String) -> [LinuxThemeIcon] { [LinuxThemeIcon(identifier: name, pixels: 1...Int.max)] }
    func loadIcon(_ icon: LinuxThemeIcon, pixels: Int) -> PlatformImage? { HostFiles.icon(named: icon.identifier, pixels: pixels) }
    func decodeThumbnail(at path: String, maximumPixels: Int) -> LinuxThumbnailPicture? { HostFiles.picture(at: path, pixels: maximumPixels) }
    func createThumbnail(_ request: LinuxThumbnailRequest, finished: @escaping () -> Void) -> PlatformObservation { HostThumbnails.create(request, finished: finished) }
}
