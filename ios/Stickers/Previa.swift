import AVFoundation
import SwiftUI

/// Reproduce en el editor el fragmento elegido, sin tener que crear el sticker.
@MainActor
final class Previa: ObservableObject {
    let reproductor = AVPlayer()
    /// Se está oyendo: un video en bucle empieza sin sonido, para no sorprender.
    @Published private(set) var suena = false
    private var url: URL?
    private var tramo = Tramo(totalMs: 1)
    private var enBucle = false
    private var turno = 0
    private var pendiente: Int?
    private var buscando = false
    private var avisoFinal: NSObjectProtocol?

    init() {
        reproductor.actionAtItemEnd = .pause
        avisoFinal = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let item = n.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.reproductor.currentItem else { return }
                if self.enBucle { self.desdeElInicio() } else { self.parar() }
            }
        }
    }

    deinit { if let avisoFinal { NotificationCenter.default.removeObserver(avisoFinal) } }

    func ver(_ url: URL, _ tramo: Tramo, conSonido: Bool, enBucle: Bool) {
        abrir(url)
        self.tramo = tramo
        self.enBucle = enBucle
        suena = conSonido
        reproductor.isMuted = !conSonido
        // Sin sonido no interrumpe la música que ya esté sonando
        if conSonido { Reproductor.activarSonido() } else { try? AVAudioSession.sharedInstance().setCategory(.ambient) }
        reproductor.currentItem?.forwardPlaybackEndTime = Conversor.tiempo(tramo.fin)
        desdeElInicio()
    }

    /// Enseña un instante mientras se arrastra la barra.
    func mostrar(_ url: URL, ms: Int) {
        abrir(url)
        turno += 1
        reproductor.pause()
        reproductor.currentItem?.forwardPlaybackEndTime = .invalid
        pendiente = ms
        buscarPendiente()
    }

    func parar() {
        turno += 1
        pendiente = nil
        reproductor.pause()
        suena = false
    }

    private func abrir(_ nueva: URL) {
        guard nueva != url else { return }
        url = nueva
        reproductor.replaceCurrentItem(with: AVPlayerItem(url: nueva))
    }

    private func desdeElInicio() {
        turno += 1
        pendiente = nil
        let este = turno
        reproductor.seek(to: Conversor.tiempo(tramo.inicio), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.turno == este else { return }
                self.reproductor.play()
            }
        }
    }

    /// Cada búsqueda espera a la anterior: si se cancelaran unas a otras, la imagen no cambiaría hasta soltar.
    private func buscarPendiente() {
        guard !buscando, let ms = pendiente else { return }
        buscando = true
        pendiente = nil
        reproductor.seek(to: Conversor.tiempo(ms), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.buscando = false
                self?.buscarPendiente()
            }
        }
    }
}

struct VistaVideo: UIViewRepresentable {
    let reproductor: AVPlayer

    final class Capa: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Capa {
        let v = Capa(), capa = v.layer as! AVPlayerLayer
        v.isUserInteractionEnabled = false
        capa.videoGravity = .resize   // el marco ya tiene la proporción del video
        capa.player = reproductor
        return v
    }

    func updateUIView(_ v: Capa, context: Context) {}
}
