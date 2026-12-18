import AppKit
import ServiceManagement

// A diagnostic for the login item: `chapter --login-item reset` unregisters and re-registers
// it, which is the only way to clear a background-task record left behind by a copy of the app
// that has since moved. Prints the state before and after.
if CommandLine.arguments.dropFirst().first == "--login-item" {
    let action = CommandLine.arguments.dropFirst(2).first ?? "status"
    print("status before:", SMAppService.mainApp.status.rawValue)
    switch action {
    case "reset":
        do {
            try SMAppService.mainApp.unregister()
            print("unregistered")
        } catch {
            print("unregister error:", error.localizedDescription)
        }
        do {
            try SMAppService.mainApp.register()
            print("registered")
        } catch {
            print("register error:", error.localizedDescription)
        }
    case "register":
        do { try SMAppService.mainApp.register(); print("registered") }
        catch { print("register error:", error.localizedDescription) }
    case "unregister":
        do { try SMAppService.mainApp.unregister(); print("unregistered") }
        catch { print("unregister error:", error.localizedDescription) }
    default:
        break
    }
    print("status after:", SMAppService.mainApp.status.rawValue)
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
