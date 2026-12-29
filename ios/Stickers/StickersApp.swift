import SwiftUI

@main
struct StickersApp: App {
    @StateObject private var paquetes = Paquetes()

    var body: some Scene {
        WindowGroup { PantallaPrincipal().environmentObject(paquetes) }
    }
}
