import Accelerate
import CoreGraphics
import Foundation
import libwebp

/// Un error que se le enseña tal cual a quien usa la app.
struct Fallo: LocalizedError {
    let errorDescription: String?
    init(_ texto: String) { errorDescription = texto }
}

/// Imagen cuadrada de 512 px en RGBA, sin premultiplicar, como la pide libwebp.
struct Lienzo {
    static let lado = 512
    static let fila = lado * 4
    private(set) var pixeles: [UInt8]

    /// `recorte` va de 0 a 1. Lo que no sea cuadrado queda centrado sobre transparente.
    init(_ origen: CGImage, recorte: CGRect) throws {
        let ancho = CGFloat(origen.width), alto = CGFloat(origen.height)
        let zona = CGRect(x: (recorte.minX * ancho).rounded(), y: (recorte.minY * alto).rounded(),
                          width: max(1, (recorte.width * ancho).rounded()), height: max(1, (recorte.height * alto).rounded()))
        guard let parte = origen.cropping(to: zona) else { throw Fallo("No se pudo recortar la imagen") }
        let lado = CGFloat(Self.lado)
        let escala = min(lado / CGFloat(parte.width), lado / CGFloat(parte.height))
        let w = (CGFloat(parte.width) * escala).rounded(), h = (CGFloat(parte.height) * escala).rounded()
        let destino = CGRect(x: ((lado - w) / 2).rounded(), y: ((lado - h) / 2).rounded(), width: w, height: h)

        var datos = [UInt8](repeating: 0, count: Self.fila * Self.lado)
        let listo = datos.withUnsafeMutableBytes { memoria -> Bool in
            guard let c = CGContext(data: memoria.baseAddress, width: Self.lado, height: Self.lado, bitsPerComponent: 8,
                                    bytesPerRow: Self.fila, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(parte, in: destino)
            var b = vImage_Buffer(data: memoria.baseAddress, height: vImagePixelCount(Self.lado),
                                  width: vImagePixelCount(Self.lado), rowBytes: Self.fila)
            return vImageUnpremultiplyData_RGBA8888(&b, &b, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        }
        guard listo else { throw Fallo("No se pudo preparar la imagen") }
        pixeles = datos
    }

    /// Cambia apenas la transparencia de una esquina, sin que se note.
    mutating func marcar() { pixeles[3] = pixeles[3] < 128 ? 1 : 254 }
}

/// Crea WebP con libwebp: iOS sabe leerlos, pero no crearlos.
enum Webp {
    static func fijo(_ imagen: Lienzo, calidad: Float) throws -> Data {
        var salida: UnsafeMutablePointer<UInt8>?
        let lado = Int32(Lienzo.lado)
        let n = WebPEncodeRGBA(imagen.pixeles, lado, lado, Int32(Lienzo.fila), calidad, &salida)
        defer { WebPFree(salida) }
        guard n > 0, let salida else { throw Fallo("No se pudo guardar la imagen") }
        return Data(bytes: salida, count: n)
    }

    /// Usa uno de cada `salto` cuadros.
    static func animar(_ cuadros: [Lienzo], duracionMs: Int, salto: Int, calidad: Float) throws -> Data {
        let fallo = Fallo("No se pudo crear la animación")
        let lado = Int32(Lienzo.lado)
        var opciones = WebPAnimEncoderOptions()
        var ajustes = WebPConfig()
        guard WebPAnimEncoderOptionsInit(&opciones) != 0, WebPConfigInit(&ajustes) != 0 else { throw fallo }
        opciones.anim_params.loop_count = 0
        opciones.kmin = 9
        opciones.kmax = 30
        ajustes.quality = calidad
        ajustes.method = 3
        guard let animacion = WebPAnimEncoderNew(lado, lado, &opciones) else { throw fallo }
        defer { WebPAnimEncoderDelete(animacion) }
        for i in stride(from: 0, to: cuadros.count, by: salto) {
            try Task.checkCancellation()
            var foto = WebPPicture()
            guard WebPPictureInit(&foto) != 0 else { throw fallo }
            defer { WebPPictureFree(&foto) }
            foto.use_argb = 1
            foto.width = lado
            foto.height = lado
            guard WebPPictureImportRGBA(&foto, cuadros[i].pixeles, Int32(Lienzo.fila)) != 0,
                  WebPAnimEncoderAdd(animacion, &foto, Int32(duracionMs * i / cuadros.count), &ajustes) != 0 else { throw fallo }
        }
        var datos = WebPData()
        WebPDataInit(&datos)
        defer { WebPDataClear(&datos) }
        guard WebPAnimEncoderAdd(animacion, nil, Int32(duracionMs), nil) != 0,
              WebPAnimEncoderAssemble(animacion, &datos) != 0, let bytes = datos.bytes else { throw fallo }
        return Data(bytes: bytes, count: datos.size)
    }

    /// Cuadros de un WebP animado; 0 si es una imagen fija.
    static func cuadros(_ webp: Data) -> Int {
        let b = [UInt8](webp)
        var n = 0, p = 12
        while p + 8 <= b.count {
            if b[p..<p + 4].elementsEqual("ANMF".utf8) { n += 1 }
            let tam = Int(b[p + 4]) | Int(b[p + 5]) << 8 | Int(b[p + 6]) << 16 | Int(b[p + 7]) << 24
            p += 8 + tam + (tam & 1)
        }
        return n
    }
}
