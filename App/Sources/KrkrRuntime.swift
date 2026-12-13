import CKiriKit
import Foundation
import KiriKit
import UIKit

/// The engine's log, `Documents/Games/<game>/logs/engine.log`: shareable from Files when
/// something goes wrong on the device.
enum KrkrLog {
    nonisolated(unsafe) static var handle: FileHandle?

    static func open(in folder: URL) {
        try? handle?.close()
        let logs = folder.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let url = logs.appendingPathComponent("engine.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        write("Cocoplayer \(version), \(UIDevice.current.model) \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
    }

    static func write(_ line: String) {
        guard let handle else { return }
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }
}

/// Loads ShioriKrkr.framework and starts the game on it. Every call is on the main thread,
/// as the engine's C interface requires.
@MainActor
enum KrkrRuntime {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private static var api: UnsafePointer<shiorikrkr_api_t>?
    /// KiriKit's own E-mote player, handed to the engine through the host table.
    nonisolated(unsafe) static var emoteTable = KrkrEmoteHost.makeTable()

    static func load() throws -> UnsafePointer<shiorikrkr_api_t> {
        if let api { return api }
        guard let frameworks = Bundle.main.privateFrameworksPath else {
            throw Failure(errorDescription: "В приложении нет папки Frameworks.")
        }
        let path = frameworks + "/ShioriKrkr.framework/ShioriKrkr"
        var error = [CChar](repeating: 0, count: 512)
        guard let loaded = shiorikrkr_load(path, &error, UInt32(error.count)) else {
            throw Failure(errorDescription: "Движок не загрузился: \(String(cString: error))")
        }
        api = loaded
        return loaded
    }

    static func start(folder: URL, exeName: String, controller: KrkrGameViewController) throws -> UnsafePointer<shiorikrkr_api_t> {
        let api = try load()
        KrkrLog.open(in: folder)

        // The game's saves live in the folder itself, as on the PC.
        let saves = folder.appendingPathComponent("saves", isDirectory: true)
        try? FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        clearEmergencyBookmarks(in: saves)
        let savedata = folder.appendingPathComponent("savedata")
        if !FileManager.default.fileExists(atPath: savedata.path) {
            try? FileManager.default.createSymbolicLink(at: savedata, withDestinationURL: saves)
        }
        installDefaultFont(in: folder)

        let context = Unmanaged.passUnretained(controller).toOpaque()
        let status: Int32 = folder.path.withCString { rootPointer in
            exeName.withCString { exePointer in
                var config = shiorikrkr_config_t()
                config.struct_size = UInt32(MemoryLayout<shiorikrkr_config_t>.size)
                config.game_root = rootPointer
                config.exe_name = exePointer
                config.cx_scheme_path = nil
                config.arguments = nil
                config.argument_count = 0
                config.log = { _, line in
                    guard let line else { return }
                    KrkrLog.write(String(cString: line))
                }
                config.log_context = nil
                config.message = { context, text, caption, buttons, count in
                    guard let context else { return 0 }
                    let message = text.map { String(cString: $0) } ?? ""
                    let title = caption.map { String(cString: $0) } ?? ""
                    let names = (0 ..< Int(count)).map { buttons?[$0].map { String(cString: $0) } ?? "OK" }
                    return MainActor.assumeIsolated {
                        let controller = Unmanaged<KrkrGameViewController>.fromOpaque(context).takeUnretainedValue()
                        return controller.ask(message, title: title, buttons: names)
                    }
                }
                config.message_context = context
                config.host_presents = 1
                return withUnsafePointer(to: &emoteTable) { emote -> Int32 in
                    config.emote = emote
                    return api.pointee.start(&config)
                }
            }
        }
        guard status == Int32(SHIORIKRKR_OK) else {
            throw Failure(errorDescription: "Игра не запустилась (код \(status)). Подробности в logs/engine.log.")
        }
        return api
    }

    /// Before the game registers its own faces the engine looks for `default.ttf` in the
    /// game folder and fails with "could not find any font" when there is none. Put the
    /// bundled face there, as the desktop engine and Shiori's app expect.
    private static func installDefaultFont(in folder: URL) {
        let target = folder.appendingPathComponent("default.ttf")
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        guard let font = Bundle.main.url(forResource: "default", withExtension: "ttf") else {
            KrkrLog.write("default.ttf: в приложении нет шрифта")
            return
        }
        do {
            try FileManager.default.copyItem(at: font, to: target)
            KrkrLog.write("default.ttf: \(font.lastPathComponent) → \(target.path)")
        } catch {
            KrkrLog.write("default.ttf: \(error.localizedDescription)")
        }
    }

    /// NEKO WORKs' KAG games load an "emergency" bookmark by themselves when the file is
    /// non-empty. Empty it before start, as the game does after reading one.
    private static func clearEmergencyBookmarks(in saves: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? []
        for name in names where name.lowercased().hasSuffix("_emergency.ksd") {
            let url = saves.appendingPathComponent(name)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
            if size > 0 {
                try? Data().write(to: url)
            }
        }
    }
}
