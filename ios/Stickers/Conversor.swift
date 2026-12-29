import AVFoundation
import ImageIO

/// Convierte videos y fotos en stickers que cumplen los límites de WhatsApp.
enum Conversor {
    static let maxMs = 9900   // WhatsApp admite 10 s; el margen evita pasarse por centésimas
    static let maxAnimado = 500 * 1024
    static let maxFijo = 100 * 1024
    private static let cuadrosPorSegundo = 10.0

    static func abrirFoto(_ url: URL) throws -> CGImage {
        let opciones = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1600] as [CFString: Any]
        guard let fuente = CGImageSourceCreateWithURL(url as CFURL, nil),
              let foto = CGImageSourceCreateThumbnailAtIndex(fuente, 0, opciones as CFDictionary) else {
            throw Fallo("Esa foto no se puede abrir")
        }
        return foto
    }

    static func duracionMs(_ url: URL) async throws -> Int {
        let d = try await AVURLAsset(url: url).load(.duration).seconds
        return d.isFinite ? Int(d * 1000) : 0
    }

    static func cuadro(_ video: URL, ms: Int) async throws -> CGImage {
        for await imagen in imagenes(video, en: [ms]) { if let imagen { return imagen } }
        throw Fallo("No se pudieron leer las imágenes del video")
    }

    static func fijo(_ imagen: Lienzo) throws -> Data {
        for calidad in stride(from: Float(90), through: 10, by: -20) {
            let datos = try Webp.fijo(imagen, calidad: calidad)
            if datos.count <= maxFijo { return datos }
        }
        throw Fallo("La imagen no cabe en 100 KB")
    }

    static func animado(_ video: URL, inicioMs: Int, finMs: Int, recorte: CGRect,
                        avance: @Sendable (Int) -> Void) async throws -> Data {
        let duracion = min(finMs - inicioMs, maxMs)
        let total = max(2, Int((Double(duracion) * cuadrosPorSegundo / 1000).rounded()))
        var cuadros: [Lienzo] = []
        cuadros.reserveCapacity(total)
        var leidos = 0
        for await imagen in imagenes(video, en: (0..<total).map({ inicioMs + duracion * $0 / total })) {
            try Task.checkCancellation()
            if let imagen {
                cuadros.append(try Lienzo(imagen, recorte: recorte))
            } else if let ultimo = cuadros.last {
                cuadros.append(ultimo)   // la imagen puede acabar un poco antes que el sonido
            }
            leidos += 1
            avance(70 * leidos / total)
        }
        guard cuadros.count >= 2 else { throw Fallo("No se pudieron leer las imágenes del video") }

        let intentos: [(salto: Int, calidad: Float)] = [(1, 60), (1, 35), (1, 18), (2, 30), (2, 12), (3, 8), (4, 2)]
        for (i, x) in intentos.enumerated() {
            var datos = try Webp.animar(cuadros, duracionMs: duracion, salto: x.salto, calidad: x.calidad)
            if Webp.cuadros(datos) < 2 {
                // Un video quieto acaba en un solo cuadro y WhatsApp rechazaría el paquete entero
                for k in cuadros.count / 2..<cuadros.count { cuadros[k].marcar() }
                datos = try Webp.animar(cuadros, duracionMs: duracion, salto: x.salto, calidad: x.calidad)
            }
            avance(70 + 25 * (i + 1) / intentos.count)
            if datos.count <= maxAnimado { return datos }
        }
        throw Fallo("El video tiene demasiado movimiento. Prueba con un fragmento más corto")
    }

    static func tiempo(_ ms: Int) -> CMTime { CMTime(value: CMTimeValue(ms), timescale: 1000) }

    /// Una imagen por cada milisegundo pedido y en ese orden; nil donde no la haya.
    private static func imagenes(_ video: URL, en ms: [Int]) -> AsyncStream<CGImage?> {
        AsyncStream { flujo in
            let g = generador(video)
            var faltan = ms.count
            flujo.onTermination = { _ in g.cancelAllCGImageGeneration() }
            g.generateCGImagesAsynchronously(forTimes: ms.map { NSValue(time: tiempo($0)) }) { _, imagen, _, _, _ in
                flujo.yield(imagen)
                faltan -= 1
                if faltan == 0 { flujo.finish() }
            }
        }
    }

    private static func generador(_ video: URL) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 960, height: 960)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        return g
    }
}
