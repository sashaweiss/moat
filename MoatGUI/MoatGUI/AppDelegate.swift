import AppKit
import MoatKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let sessionManager: SessionManager
    private let settingsManager: SettingsManager

    private let sessionsModel: SessionsModel

    private var mainWindowController: MainWindowController?
    private var settingsWindowController: SettingsWindowController?

    static func main() {
        let application = NSApplication.shared
        // `NSApplication.delegate` is weak, but `run()` doesn't return until
        // the app quits, so this keeps the delegate alive.
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }

    override init() {
        let environment = HostEnvironment()
        Self.migrate(environment: environment)

        do {
            self.settingsManager = try SettingsManager.load(environment: environment)
        } catch {
            Logger.error("Couldn't load settings: \(error)")
            let alert = NSAlert(error: error)
            alert.messageText = "Moat couldn't read its settings."
            alert.informativeText = """
            Fix or remove \(environment.settingsFile.path), then reopen \
            Moat.

            \(error)
            """
            alert.runModal()
            exit(1)
        }
        for warning in settingsManager.warnings {
            Logger.warn("Settings: \(warning)")
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Continue with these settings?"
            alert.informativeText = warning
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Quit")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                break
            default:
                exit(1)
            }
        }
        self.sessionManager = SessionManager(
            environment: environment,
            settingsManager: settingsManager,
        )
        self.sessionsModel = SessionsModel(
            settingsManager: settingsManager,
            sessionManager: sessionManager,
        )

        super.init()
    }

    /// Runs each migration `environment`'s state needs, asking first. Exits if
    /// the user declines one, or if one can't be done.
    private static func migrate(environment: HostEnvironment) {
        let migrator = Migrator(environment: environment)
        while true {
            let migration: Migration?
            do {
                migration = try migrator.nextMigration()
            } catch {
                Logger.error("Couldn't check for migrations: \(error)")
                let alert = NSAlert(error: error)
                alert.messageText = "Moat can't migrate its settings and sessions."
                alert.informativeText = "\(error)"
                alert.runModal()
                exit(1)
            }
            guard let migration else {
                return
            }

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Moat needs to migrate its settings and sessions."
            alert.informativeText = migration.summary(environment: environment)
            alert.addButton(withTitle: "Migrate")
            alert.addButton(withTitle: "Quit")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                break
            default:
                exit(1)
            }

            do {
                try migrator.run(migration)
            } catch {
                Logger.error("Couldn't run migration \(migration): \(error)")
                let alert = NSAlert(error: error)
                alert.messageText = "Moat couldn't migrate its settings and sessions."
                alert.informativeText = "\(error)"
                alert.runModal()
                exit(1)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.mainMenu = makeMainMenu()

        sessionsModel.reloadSessions()
        Task {
            await sessionsModel.updateStatuses()
        }

        let mainWindowController = MainWindowController(model: sessionsModel)
        mainWindowController.showWindow(nil)
        self.mainWindowController = mainWindowController

        NSApplication.shared.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication,
    ) -> Bool {
        true
    }

    func applicationShouldTerminate(
        _ sender: NSApplication,
    ) -> NSApplication.TerminateReply {
        let localRunningSessionNames = sessionsModel.localRunningSessionNames
        if localRunningSessionNames.isEmpty {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.messageText = "Quit \(ProcessInfo.processInfo.processName)?"
        alert.informativeText = """
        \(localRunningSessionNames.count) sessions will be stopped:

        \(localRunningSessionNames.joined(separator: "\n"))
        """
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            break
        default:
            return .terminateCancel
        }

        Task {
            await sessionsModel.stopAll()
            NSApplication.shared.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc
    private func showSettings(_ sender: Any?) {
        let settingsWindowController = settingsWindowController
            ?? SettingsWindowController(
                settingsManager: settingsManager,
                sessionsModel: sessionsModel,
            )
        self.settingsWindowController = settingsWindowController
        Task {
            await settingsWindowController.show()
        }
    }

    /// Closes the Settings window. Only the Settings window closes from the
    /// menu, since closing the main window quits the app.
    @objc
    private func closeSettings(_ sender: Any?) {
        settingsWindowController?.window?.performClose(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(closeSettings(_:)):
            settingsWindowController?.window?.isKeyWindow ?? false
        default:
            true
        }
    }

    /// The Moat, File, Edit, and Window menus.
    private func makeMainMenu() -> NSMenu {
        let appName = ProcessInfo.processInfo.processName

        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "About \(appName)",
            action: #selector(
                NSApplication.orderFrontStandardAboutPanel(_:)
            ),
            keyEquivalent: "",
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Settings…",
            action: #selector(showSettings(_:)),
            keyEquivalent: ",",
        ).target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit \(appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q",
        )

        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(
            withTitle: "Close",
            action: #selector(closeSettings(_:)),
            keyEquivalent: "w",
        ).target = self

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(
            withTitle: "Copy",
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c",
        )
        editMenu.addItem(
            withTitle: "Paste",
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v",
        )

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m",
        )
        windowMenu.addItem(
            withTitle: "Zoom",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: "",
        )
        NSApplication.shared.windowsMenu = windowMenu

        let mainMenu = NSMenu()
        for menu in [appMenu, fileMenu, editMenu, windowMenu] {
            let item = mainMenu.addItem(
                withTitle: menu.title,
                action: nil,
                keyEquivalent: "",
            )
            item.submenu = menu
        }
        return mainMenu
    }
}
