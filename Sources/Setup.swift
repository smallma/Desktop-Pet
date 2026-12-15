import Foundation
import ApplicationServices
import EventKit

// No inbox, calendar contents, application titles or model output are needed here.
enum LocalSetup {
    struct Options: Decodable {
        let enable: [String]
        let disable: [String]
        let model: Model?
        struct Model: Decodable {
            let key: String
            let instance: String
        }
    }
    static let keys = ["observe": "observing", "notes": "brainEnabled",
                       "accessibility": "workContentEnabled", "ocr": "screenContentEnabled",
                       "sessions": "enableSessionScanner"]
    enum SetupError: Error { case invalidOptions, saveFailed }

    static func apply(_ data: Data, to prefs: UserDefaults) throws {
        let options = try JSONDecoder().decode(Options.self, from: data)
        let on = Set(options.enable), off = Set(options.disable)
        guard on.isDisjoint(with: off), on.union(off).isSubset(of: Set(keys.keys).union(["news"])) else {
            throw SetupError.invalidOptions
        }
        if let model = options.model {
            guard [model.key, model.instance].allSatisfy({ !$0.isEmpty && $0.count <= 256 }) else {
                throw SetupError.invalidOptions
            }
            prefs.set(model.key, forKey: "modelKey")
            prefs.set(model.instance, forKey: "modelInstance")
            prefs.set(model.key, forKey: "modelName")
        }
        for (name, key) in keys where on.contains(name) || off.contains(name) {
            prefs.set(on.contains(name), forKey: key)
        }
        if on.contains("news") || off.contains("news") {
            var modes = Set(prefs.stringArray(forKey: "chatterModes") ?? ChatterMode.defaults.map(\.rawValue))
            if on.contains("news") { modes.insert("news") } else { modes.remove("news") }
            prefs.set(modes.sorted(), forKey: "chatterModes")
            prefs.set(true, forKey: "localOnlyMigrated")
        }
        guard prefs.synchronize() else { throw SetupError.saveFailed }
    }

    static func report() throws {
        let prefs = UserDefaults.standard
        var status = keys.mapValues { prefs.bool(forKey: $0) }
        status["news"] = prefs.stringArray(forKey: "chatterModes")?.contains("news") ?? false
        status["modelConfigured"] = prefs.string(forKey: "modelKey")?.isEmpty == false
        status["accessibilityGranted"] = AXIsProcessTrusted()
        status["captureGranted"] = CGPreflightScreenCaptureAccess()
        if #available(macOS 14, *) {
            status["calendarGranted"] = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        } else {
            status["calendarGranted"] = EKEventStore.authorizationStatus(for: .event) == .authorized
        }
        let data = try JSONEncoder().encode(status)
        print(String(decoding: data, as: UTF8.self))
    }
}
