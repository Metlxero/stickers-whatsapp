import AVFoundation
import SwiftUI

/// Los dos paquetes y el botón para pasarlos a WhatsApp.
struct PantallaPrincipal: View {
    @EnvironmentObject private var paquetes: Paquetes
    @StateObject private var reproductor = Reproductor()
    @State private var buscaFoto = false
    @State private var foto: NSItemProvider?
    @State private var buscaArchivo = false
    @State private var abriendo = false
    @State private var elegido: Archivo?
    @State private var enlace: URL?
    @State private var descargado: Archivo?
    @State private var aviso: String?

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Elige un video, una foto o un enlace de TikTok, recórtalo y pásalo a WhatsApp con hasta 9,9 segundos de sonido.")
                        .foregroundStyle(.secondary)
                    Button { reproductor.parar(); buscaFoto = true } label: { Text(abriendo ? "Abriendo…" : "Elegir de Fotos").ancho() }
                        .buttonStyle(.borderedProminent)
                    Button { buscaArchivo = true } label: { Text("Elegir de Archivos").ancho() }
                        .buttonStyle(.bordered)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enlace de TikTok").fontWeight(.semibold)
                            Text("Allí toca Compartir y Copiar enlace.").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if #available(iOS 16, *) {
                            // El botón de Apple lee lo copiado sin pedir permiso
                            PasteButton(supportedContentTypes: [.url, .plainText], payloadAction: pegar).buttonBorderShape(.capsule)
                        } else {
                            Button("Pegar") { abrirEnlace(UIPasteboard.general.string) }
                                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                        }
                    }
                    .padding(.top, 8)
                    ForEach(Tipo.allCases) { t in
                        if !paquetes.lista(t).isEmpty { paquete(t) }
                    }
                }
                .disabled(abriendo)
                .padding(20)
            }
            .navigationTitle("Stickers")
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $buscaFoto, onDismiss: {
            guard let f = foto else { return }
            foto = nil
            abrir { try await Archivo.deFotos(f) }
        }) { SelectorFotos(filtro: .any(of: [.videos, .images]), elegido: $foto).ignoresSafeArea() }
        .fileImporter(isPresented: $buscaArchivo, allowedContentTypes: [.movie, .image]) { r in
            abrir { try Archivo(ajeno: r.get()) }
        }
        .fullScreenCover(item: $elegido, onDismiss: Archivo.borrarCopias) { Editor(archivo: $0) }
        .sheet(isPresented: Binding(get: { enlace != nil }, set: { if !$0 { enlace = nil } }), onDismiss: {
            elegido = descargado
            descargado = nil
        }) {
            if let enlace { PantallaEnlace(enlace: enlace) { descargado = $0 } }
        }
        .avisar($aviso)
        .onAppear(perform: Archivo.borrarCopias)
    }

    private func abrirEnlace(_ texto: String?) {
        reproductor.parar()
        enlace = Enlace.en(texto)
        if enlace == nil { aviso = "Lo que copiaste no es un enlace de TikTok." }
    }

    private func pegar(_ copiado: [NSItemProvider]) {
        guard let p = copiado.first else { return }
        let recibir = { @Sendable (texto: String?) in Task { @MainActor in abrirEnlace(texto) } }
        if p.canLoadObject(ofClass: URL.self) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in _ = recibir(url?.absoluteString) }
        } else {
            _ = p.loadObject(ofClass: String.self) { texto, _ in _ = recibir(texto) }
        }
    }

    private func abrir(_ leer: @escaping () async throws -> Archivo) {
        reproductor.parar()
        abriendo = true
        Task {
            do { elegido = try await leer() } catch { aviso = "Ese archivo no se puede abrir. Prueba con otro video o foto." }
            abriendo = false
        }
    }

    @ViewBuilder private func paquete(_ t: Tipo) -> some View {
        let lista = paquetes.lista(t), faltan = Paquetes.minimo - lista.count
        Text(t.titulo).font(.title2.bold()).padding(.top, 20)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
            ForEach(lista) { s in ficha(s, t) }
        }
        Text(faltan > 0 ? (faltan == 1 ? "Falta 1 sticker" : "Faltan \(faltan) stickers") + ": WhatsApp pide al menos 3."
             : "Toca un sticker para verlo y oírlo. Mantenlo pulsado para borrarlo.")
            .font(.subheadline).foregroundStyle(.secondary)
        Button {
            reproductor.parar()
            do { try paquetes.pasarAWhatsApp(t) } catch { aviso = error.localizedDescription }
        } label: { Text("Añadir a WhatsApp").ancho() }
            .buttonStyle(.borderedProminent)
            .disabled(faltan > 0)
    }

    private func ficha(_ s: Sticker, _ t: Tipo) -> some View {
        let imagen = paquetes.archivo(s.imagen, t)
        return Button {
            reproductor.tocar(s, imagen: imagen, sonido: s.conSonido ? paquetes.archivo(s.m4a, t) : nil)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground))
                Miniatura(url: imagen, cuadro: reproductor.actual == s ? reproductor.cuadro : nil).padding(8)
            }
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if s.conSonido {
                    Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(.white)
                        .padding(5).background(.black.opacity(0.55), in: Circle()).padding(6)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s.conSonido ? "Sticker con sonido" : "Sticker sin sonido")
        .contextMenu {
            Button("Borrar", systemImage: "trash", role: .destructive) {
                reproductor.parar()
                do { try paquetes.borrar(s, t) } catch { aviso = "No se pudo borrar." }
            }
        }
    }
}

/// El primer cuadro del sticker, o el que toque mientras se reproduce.
private struct Miniatura: View {
    let url: URL
    let cuadro: CGImage?
    @State private var primero: UIImage?

    var body: some View {
        Group {
            if let cuadro { Image(decorative: cuadro, scale: 1).resizable() }
            else if let primero { Image(uiImage: primero).resizable() }
            else { Color.clear }
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: url) { primero = await UIImage(contentsOfFile: url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 320, height: 320)) }
    }
}

/// Reproduce una vez la animación y el sonido del sticker que se toca.
@MainActor
final class Reproductor: ObservableObject {
    @Published private(set) var actual: Sticker?
    @Published private(set) var cuadro: CGImage?
    private var audio: AVAudioPlayer?
    private var turno = 0

    func tocar(_ s: Sticker, imagen: URL, sonido: URL?) {
        let repetido = actual == s
        parar()
        if repetido { return }
        actual = s
        let este = turno
        if let sonido {
            Reproductor.activarSonido()
            audio = try? AVAudioPlayer(contentsOf: sonido)
            audio?.play()
        }
        var vistos = 0
        CGAnimateImageAtURLWithBlock(imagen as CFURL, nil) { [weak self] i, imagen, fin in
            MainActor.assumeIsolated {
                guard let self, self.turno == este else { fin.pointee = true; return }
                vistos += 1
                if i == 0 && vistos > 1 { fin.pointee = true; self.parar(); return }
                self.cuadro = imagen
            }
        }
        if let d = audio?.duration {   // en una imagen fija manda el sonido
            Task {
                await esperar(ms: Int(d * 1000) + 100)
                if turno == este { parar() }
            }
        }
    }

    func parar() {
        turno += 1
        audio?.stop()
        audio = nil
        actual = nil
        cuadro = nil
    }

    /// Para que se oiga aunque el iPhone esté en silencio.
    static func activarSonido() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }
}

extension View {
    func ancho() -> some View { font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 36) }

    func avisar(_ texto: Binding<String?>) -> some View {
        alert(texto.wrappedValue ?? "", isPresented: Binding(get: { texto.wrappedValue != nil }, set: { if !$0 { texto.wrappedValue = nil } })) {
            Button("Entendido") {}
        }
    }
}
