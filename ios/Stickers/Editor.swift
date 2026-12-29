import AVFoundation
import SwiftUI

/// Recorta un video o una foto, elige su sonido y lo guarda como sticker.
struct Editor: View {
    let archivo: Archivo
    @EnvironmentObject private var paquetes: Paquetes
    @Environment(\.dismiss) private var cerrar

    @State private var imagen: CGImage?
    @State private var recorte = CGRect(x: 0, y: 0, width: 1, height: 1)
    @State private var conMovimiento = true
    @State private var delVideo: Tramo?          // nil si es una foto
    @State private var sonidoPropio = false      // el video trae sonido
    @State private var otroSonido: URL?
    @State private var tramoOtro = Tramo(totalMs: 1)

    @State private var avance: Int?
    @State private var tarea: Task<Void, Never>?
    @State private var aviso: String?
    @State private var audio: AVPlayer?
    @State private var parada: Task<Void, Never>?
    @State private var buscaVideo = false
    @State private var buscaArchivo = false
    @State private var video: NSItemProvider?

    private var ocupado: Bool { avance != nil }
    private var animado: Bool { delVideo != nil && conMovimiento }
    /// En un video con movimiento el sonido es el suyo: así imagen y audio van juntos.
    private var sonido: URL? { animado || otroSonido == nil ? (sonidoPropio ? archivo.url : nil) : otroSonido }
    private var usaOtro: Bool { !animado && otroSonido != nil }

    var body: some View {
        NavigationView {
            Group {
                if let imagen { contenido(imagen) } else { ProgressView("Abriendo…") }
            }
            .navigationTitle("Nuevo sticker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { tarea?.cancel(); cerrar() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled()
        .task { await abrir() }
        .onDisappear { callar(); UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $buscaVideo, onDismiss: {
            guard let v = video else { return }
            video = nil
            ponerSonido { try await Archivo.deFotos(v).url }
        }) { SelectorFotos(filtro: .videos, elegido: $video).ignoresSafeArea() }
        .fileImporter(isPresented: $buscaArchivo, allowedContentTypes: [.audio, .movie]) { r in
            ponerSonido { try Archivo(ajeno: r.get()).url }
        }
        .avisar($aviso)
    }

    private func contenido(_ imagen: CGImage) -> some View {
        VStack(spacing: 12) {
            VStack(spacing: 12) {
                VistaRecorte(imagen: imagen, recorte: $recorte).frame(minHeight: 160)
                HStack {
                    Button { recorte = .cuadrado(en: imagen) } label: { Text("Cuadrado").ancho() }
                    Button { recorte = CGRect(x: 0, y: 0, width: 1, height: 1) } label: { Text("Sin recorte").ancho() }
                }
                if delVideo != nil {
                    Picker("Tipo", selection: $conMovimiento) {
                        Text("Con movimiento").tag(true)
                        Text("Imagen fija").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: conMovimiento) { _ in callar() }
                }
                if usaOtro {
                    VistaTramo(tramo: $tramoOtro) { callar() }
                } else if let t = delVideo {
                    VistaTramo(tramo: Binding(get: { t }, set: { delVideo = $0 })) { callar(); actualizarCuadro() }
                }
                HStack {
                    if sonido != nil {
                        Button { escuchar() } label: { Text(audio == nil ? "Escuchar" : "Parar").ancho() }
                    }
                    if !animado {
                        Menu {
                            Button("De un video de Fotos", systemImage: "photo") { callar(); buscaVideo = true }
                            Button("De Archivos", systemImage: "folder") { callar(); buscaArchivo = true }
                        } label: { Text(sonido == nil ? "Poner sonido" : "Cambiar sonido").ancho() }
                    }
                }
            }
            .buttonStyle(.bordered)
            .disabled(ocupado)
            Button { crear() } label: { Text(avance.map { "Creando… \($0) %" } ?? "Crear sticker").ancho().monospacedDigit() }
                .buttonStyle(.borderedProminent)
                .disabled(ocupado)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(20)
    }

    // MARK: - Acciones

    private func abrir() async {
        guard imagen == nil else { return }
        do {
            if archivo.esVideo {
                let ms = try await Conversor.duracionMs(archivo.url)
                guard ms >= 200 else { throw Fallo("El video es demasiado corto") }
                let primera = try await Conversor.cuadro(archivo.url, ms: 0)
                sonidoPropio = await Sonido.tiene(archivo.url)
                delVideo = Tramo(totalMs: ms)
                imagen = primera
            } else {
                imagen = try Conversor.abrirFoto(archivo.url)
            }
        } catch {
            guard !Task.isCancelled else { return }
            aviso = "Ese archivo no se puede abrir. Cancela y prueba con otro video o foto."
        }
    }

    private func actualizarCuadro() {
        guard let ms = delVideo?.inicio else { return }
        Task {
            if let nueva = try? await Conversor.cuadro(archivo.url, ms: ms), delVideo?.inicio == ms { imagen = nueva }
        }
    }

    private func ponerSonido(_ leer: @escaping () async throws -> URL) {
        Task {
            do {
                let url = try await leer()
                guard await Sonido.tiene(url) else { throw Fallo("vacío") }
                let ms = try await Conversor.duracionMs(url)
                guard ms >= 200 else { throw Fallo("corto") }
                tramoOtro = Tramo(totalMs: ms)
                otroSonido = url
            } catch {
                aviso = "Ese archivo no tiene un sonido que se pueda usar."
            }
        }
    }

    private func escuchar() {
        if audio != nil { return callar() }
        guard let sonido, let t = usaOtro ? tramoOtro : delVideo else { return }
        Reproductor.activarSonido()
        let a = AVPlayer(url: sonido)
        audio = a
        parada = Task {
            await a.seek(to: Conversor.tiempo(t.inicio), toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            a.play()
            await esperar(ms: t.fin - t.inicio)
            if !Task.isCancelled { callar() }
        }
    }

    private func callar() {
        parada?.cancel()
        audio?.pause()
        audio = nil
    }

    private func crear() {
        callar()
        guard let imagen else { return }
        let url = archivo.url, r = recorte, animado = animado, sonido = sonido
        let video = delVideo ?? Tramo(totalMs: 1), tramoSonido = usaOtro ? tramoOtro : video
        avance = 0
        UIApplication.shared.isIdleTimerDisabled = true
        tarea = Task {
            do {
                let trabajo = Task.detached(priority: .userInitiated) { () -> (Data, [Int16]?) in
                    let webp = animado
                        ? try await Conversor.animado(url, inicioMs: video.inicio, finMs: video.fin, recorte: r) { n in
                            Task { @MainActor in if avance != nil { avance = n } }
                        }
                        : try Conversor.fijo(Lienzo(imagen, recorte: r))
                    guard let sonido else { return (webp, nil) }
                    return (webp, try await Sonido.leer(sonido, inicioMs: tramoSonido.inicio, finMs: tramoSonido.fin))
                }
                let (webp, pcm) = try await withTaskCancellationHandler { try await trabajo.value } onCancel: { trabajo.cancel() }
                try Task.checkCancellation()
                try paquetes.anadir(animado ? .animados : .fijos, webp: webp, sonido: pcm)
                cerrar()
            } catch is CancellationError {
                // se cerró la pantalla
            } catch {
                aviso = "No se pudo crear. " + ((error as? Fallo)?.errorDescription ?? "Prueba con otro fragmento") + "."
            }
            avance = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
