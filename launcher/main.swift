// Lanzador de Stickers. Vive en el Dock mientras el servidor que arrancó siga encendido.
import AppKit

let port = UInt16(ProcessInfo.processInfo.environment["PORT"] ?? "") ?? 8020
let home = URL(string: "http://localhost:\(port)")!
let project = URL(fileURLWithPath: Bundle.main.object(forInfoDictionaryKey: "ProjectPath") as? String ?? "/")
let logFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Stickers WhatsApp.log")

final class Launcher: NSObject, NSApplicationDelegate {
    private var server: Process?
    private var ready = false
    private var stopping = false

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        DispatchQueue.global(qos: .userInitiated).async { self.launch() }
    }

    /// Clic en el ícono con la app ya abierta.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if ready { openPage() }
        return false
    }

    @objc func openPage() { NSWorkspace.shared.open(home) }

    // MARK: Arranque (fuera del hilo principal)

    private func launch() {
        if isOurs() {  // ya estaba encendido: solo se abre la página
            DispatchQueue.main.async { self.openPage(); self.quitSoon() }
            return
        }
        if portBusy() {
            return fail("El puerto \(port) está ocupado", "Lo está usando otro programa. Ciérralo y vuelve a abrir Stickers.")
        }
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: project.path)
        } catch CocoaError.fileReadNoPermission {
            return fail("Falta permiso para leer el proyecto", "Actívalo en Ajustes del Sistema > Privacidad y seguridad > Archivos y carpetas > Stickers.")
        } catch {
            return fail("No encuentro el proyecto", "Estaba en \(project.path).\n\nSi moviste la carpeta, ejecuta ./launcher/crear-app.sh dentro de ella.")
        }
        let pythons = [project.appendingPathComponent("herramientas/python/bin/python3").path,  // lo que descarga el instalador
                       "/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        guard let python = pythons.first(where: FileManager.default.isExecutableFile) else {
            return fail("Falta Python 3", "Ejecuta otra vez «Instalar en Mac».")
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["web.py"]
        p.currentDirectoryURL = project
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        env["PORT"] = "\(port)"
        env["NO_OPEN"] = "1"  // la página la abre esta app
        p.environment = env
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        if let log = try? FileHandle(forWritingTo: logFile) { p.standardOutput = log; p.standardError = log }
        p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { _ in DispatchQueue.main.async { self.serverExited(p) } }
        do { try p.run() } catch {
            return fail("No se pudo arrancar el servidor", error.localizedDescription)
        }
        DispatchQueue.main.async { self.server = p }

        let limit = Date().addingTimeInterval(20)
        while p.isRunning && Date() < limit {
            if isOurs() {
                DispatchQueue.main.async { self.ready = true; self.openPage() }
                return
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        if p.isRunning {
            DispatchQueue.main.async { self.stopping = true }
            p.terminate()
            fail("El servidor no responde", "Pasaron 20 segundos sin que terminara de arrancar. Detalles en \(logFile.path)")
        }
    }

    private func serverExited(_ p: Process) {
        server = nil
        // Un cierre normal o con SIGTERM es correcto; cualquier otro final es un fallo.
        let clean = p.terminationStatus == 0 || (p.terminationReason == .uncaughtSignal && [SIGTERM, SIGINT].contains(p.terminationStatus))
        if stopping { return }
        if ready && clean { NSApp.terminate(nil); return }
        let log = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        fail("El servidor se cerró de forma inesperada", String(log.suffix(600)) + "\n\nRegistro completo: \(logFile.path)")
    }

    // MARK: Salir = apagar el servidor que arrancó esta app

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard let p = server, p.isRunning, !stopping else { return .terminateNow }
        stopping = true
        DispatchQueue.global().async {
            p.terminate()
            let limit = Date().addingTimeInterval(8)
            while p.isRunning && Date() < limit { Thread.sleep(forTimeInterval: 0.1) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            DispatchQueue.main.async { app.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    // MARK: Utilidades

    private func isOurs() -> Bool {
        let r = URLRequest(url: home.appendingPathComponent("api/status"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        var body = ""
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: r) { data, _, _ in
            body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            done.signal()
        }.resume()
        done.wait()
        return body.contains("\"stickers-whatsapp\"")
    }

    private func portBusy() -> Bool {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    private func fail(_ title: String, _ text: String) {
        DispatchQueue.main.async {
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = title
            a.informativeText = text
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
            NSApp.terminate(nil)
        }
    }

    private func quitSoon() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) } }

    private func buildMenu() {
        let menu = NSMenu()
        let open = NSMenuItem(title: "Abrir en el navegador", action: #selector(openPage), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Salir de Stickers", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let root = NSMenuItem()
        root.submenu = menu
        NSApp.mainMenu = NSMenu()
        NSApp.mainMenu?.addItem(root)
    }
}

let app = NSApplication.shared
let launcher = Launcher()
app.delegate = launcher
app.setActivationPolicy(.regular)
app.run()
