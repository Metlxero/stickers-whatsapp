import AVFoundation
import XCTest
@testable import Stickers

/// Crea sus propios videos y comprueba lo que se le entrega a WhatsApp.
final class Pruebas: XCTestCase {
    private var carpeta: URL!

    override func setUpWithError() throws {
        carpeta = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: carpeta) }

    @MainActor
    func testPaqueteCompleto() async throws {
        let video = try await crearVideo(segundos: 12, quieto: false)
        let todo = CGRect(x: 0, y: 0, width: 1, height: 1)
        let ajustes = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let paquetes = Paquetes(raiz: carpeta.appendingPathComponent("p"), ajustes: ajustes)
        let tramo = Tramo(totalMs: try await Conversor.duracionMs(video))
        XCTAssertEqual(tramo.fin, 9900)
        let webp = try await Conversor.animado(video, inicioMs: 0, finMs: tramo.fin, recorte: todo) { _ in }
        let pcm = try await Sonido.leer(video, inicioMs: 0, finMs: tramo.fin)
        XCTAssertEqual(Double(pcm.count) / Sonido.hz, 9.9, accuracy: 0.03)
        for _ in 0..<3 { try paquetes.anadir(a: .animados, webp: webp, sonido: pcm) }

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: paquetes.paraWhatsApp(try XCTUnwrap(paquetes.paquete("animados")))) as? [String: Any])
        XCTAssertEqual(json["animated_sticker_pack"] as? Bool, true)
        let icono = try XCTUnwrap(Data(base64Encoded: json["tray_image"] as! String))
        XCTAssertLessThanOrEqual(icono.count, 50 * 1024)
        XCTAssertEqual(UIImage(data: icono)?.size, CGSize(width: 96, height: 96))
        let stickers = try XCTUnwrap(json["stickers"] as? [[String: Any]])
        XCTAssertEqual(stickers.count, 3)
        let imagen = try XCTUnwrap(Data(base64Encoded: stickers[0]["image_data"] as! String))
        XCTAssertLessThanOrEqual(imagen.count, 500 * 1024)
        XCTAssertGreaterThan(Webp.cuadros(imagen), 10)
        let sonido = try XCTUnwrap(Data(base64Encoded: stickers[0]["sound_data"] as! String))
        XCTAssertLessThanOrEqual(sonido.count, 100 * 1024)
        XCTAssertEqual(duracionOpus(sonido), 9.9, accuracy: 0.03)

        try dejar(webp, "animado.webp"); try dejar(sonido, "sonido.opus"); try dejar(paquetes.paraWhatsApp(try XCTUnwrap(paquetes.paquete("animados"))), "paquete.json")

        // Un segundo paquete con su nombre, aparte del primero
        let gatos = Paquete.nuevo(try paquetes.revisar(nombre: "  Gatos   de casa ", animado: true), animado: true)
        try paquetes.anadir(a: gatos, webp: webp, sonido: nil)
        try paquetes.anadir(a: gatos, webp: webp, sonido: pcm)
        XCTAssertEqual(paquetes.ultimo(animado: true).id, gatos.id)
        XCTAssertThrowsError(try paquetes.revisar(nombre: "gatos de casa", animado: true))
        XCTAssertThrowsError(try paquetes.revisar(nombre: " ", animado: true))
        XCTAssertNoThrow(try paquetes.revisar(nombre: "Gatos de casa", animado: false))
        let segundo = try XCTUnwrap(JSONSerialization.jsonObject(with: paquetes.paraWhatsApp(try XCTUnwrap(paquetes.paquete(gatos.id)))) as? [String: Any])
        XCTAssertEqual(segundo["name"] as? String, "Gatos de casa")
        XCTAssertNotEqual(segundo["identifier"] as? String, json["identifier"] as? String)
        XCTAssertEqual((segundo["stickers"] as? [Any])?.count, 2)
        try paquetes.renombrar(gatos.id, "Perros")

        // Se conserva al volver a abrir la app
        let otra = Paquetes(raiz: carpeta.appendingPathComponent("p"), ajustes: ajustes)
        XCTAssertEqual(otra.todos.map(\.nombre), ["Mis stickers animados", "Perros"])
        try otra.borrar(otra.todos[0].stickers[0], de: "animados")
        XCTAssertEqual(otra.paquete("animados")?.stickers.count, 2)
        try otra.borrarPaquete(gatos.id)
        XCTAssertNil(otra.paquete(gatos.id))
        XCTAssertEqual(otra.paquete("animados")?.stickers.count, 2)
        XCTAssertEqual(otra.ultimo(animado: true).id, "animados")
    }

    /// Los stickers creados con la versión 1.1, que guardaba solo la lista, no se pierden al actualizar.
    @MainActor
    func testPaquetesDeLaVersionAnterior() throws {
        let vieja = carpeta.appendingPathComponent("p/fijos")
        try FileManager.default.createDirectory(at: vieja, withIntermediateDirectories: true)
        try Data(#"[{"id":"A","conSonido":true},{"id":"B","conSonido":false}]"#.utf8).write(to: vieja.appendingPathComponent("paquete.json"))
        let paquetes = Paquetes(raiz: carpeta.appendingPathComponent("p"), ajustes: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
        XCTAssertEqual(paquetes.todos.map(\.nombre), ["Mis stickers"])
        XCTAssertEqual(paquetes.todos[0].stickers.map(\.id), ["A", "B"])
        try paquetes.renombrar("fijos", "Los de siempre")
        XCTAssertEqual(Paquetes(raiz: carpeta.appendingPathComponent("p")).paquete("fijos")?.nombre, "Los de siempre")
    }

    /// WhatsApp rechaza el paquete si un sticker animado tiene un solo cuadro.
    func testVideoQuietoSigueAnimado() async throws {
        let video = try await crearVideo(segundos: 2, quieto: true)
        let webp = try await Conversor.animado(video, inicioMs: 0, finMs: 2000, recorte: CGRect(x: 0, y: 0, width: 1, height: 1)) { _ in }
        XCTAssertGreaterThanOrEqual(Webp.cuadros(webp), 2)
    }

    func testFotoCentradaSobreTransparente() async throws {
        let video = try await crearVideo(segundos: 1, quieto: true)
        let lienzo = try Lienzo(await Conversor.cuadro(video, ms: 0), recorte: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(lienzo.pixeles[3], 0)
        XCTAssertEqual(lienzo.pixeles[(256 * 512 + 256) * 4 + 3], 255)
        let webp = try Conversor.fijo(lienzo)
        XCTAssertLessThanOrEqual(webp.count, 100 * 1024)
        XCTAssertEqual(Webp.cuadros(webp), 0)
        try dejar(webp, "fijo.webp")
    }

    /// El tono empieza en el segundo 1: el sonido no puede adelantarse ni atrasarse.
    func testSonidoEnSuSitio() async throws {
        let video = try await crearVideo(segundos: 4, quieto: true)
        let pcm = try await Sonido.leer(video, inicioMs: 500, finMs: 2500)
        let primero = try XCTUnwrap(pcm.firstIndex { abs(Int($0)) > 8000 })
        XCTAssertEqual(Double(primero) / Sonido.hz, 0.5, accuracy: 0.03)
        try dejar(Sonido.opus(pcm), "tono-en-medio-segundo.opus")
    }

    func testEnlace() {
        XCTAssertEqual(Enlace.en("Mira esto https://vm.tiktok.com/ZMabc123/ en TikTok")?.absoluteString, "https://vm.tiktok.com/ZMabc123/")
        XCTAssertEqual(Enlace.en("http://www.tiktok.com/@a.b/video/12?x=1")?.absoluteString, "https://www.tiktok.com/@a.b/video/12?x=1")
        XCTAssertEqual(Enlace.en("vt.tiktok.com/ZS1/")?.absoluteString, "https://vt.tiktok.com/ZS1/")
        XCTAssertNil(Enlace.en("https://notiktok.com/video/1"))
        XCTAssertNil(Enlace.en("https://ejemplo.com/?u=https://www.tiktok.com/x"))
        XCTAssertNil(Enlace.en(nil))
    }

    /// Necesita internet: `TEST_RUNNER_ENLACES="https://… https://…" xcodebuild test …`.
    @MainActor
    func testEnlacesReales() async throws {
        guard let lista = ProcessInfo.processInfo.environment["ENLACES"] else { throw XCTSkip("Sin enlaces") }
        for texto in lista.split(separator: " ").map(String.init) {
            let pagina = Pagina(), inicio = Date()
            pagina.web.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
            var archivo: Archivo?
            pagina.alTerminar = { archivo = $0 }
            let enlace = try XCTUnwrap(Enlace.en(texto))
            let tarea = Task { await pagina.abrir(enlace) }
            while archivo == nil, !pagina.fallo, Date().timeIntervalSince(inicio) < 25 { await esperar(ms: 200) }
            let vista = archivo == nil ? try? await pagina.web.evaluateJavaScript("document.body.innerText.slice(0, 300)") as? String : nil
            pagina.cancelar()
            tarea.cancel()
            let ms = if let archivo { try await Conversor.duracionMs(archivo.url) } else { 0 }
            print("ENLACE \(texto) → \(ms) ms de video en \(Int(Date().timeIntervalSince(inicio))) s. \(pagina.estado) \(pagina.web.url?.path ?? "") \((vista ?? "").replacingOccurrences(of: "\n", with: " | "))")
        }
    }

    func testSoloPaginasDeVideo() {
        func p(_ s: String) -> Enlace.Pagina { Enlace.pagina(URL(string: s)) }
        XCTAssertEqual(p("https://www.tiktok.com/@ana/video/7106594312292453675?_r=1"), .video)
        XCTAssertEqual(p("https://m.tiktok.com/v/7106594312292453675.html"), .video)
        XCTAssertEqual(p("https://www.tiktok.com/@ana/photo/7106594312292453675"), .fotos)
        for s in ["https://www.tiktok.com/?_r=1", "https://www.tiktok.com", "https://www.tiktok.com/@ana", "https://www.tiktok.com/foryou"] { XCTAssertEqual(p(s), .sinVideo, s) }
        XCTAssertEqual(p("https://vm.tiktok.com/ZTR45GpSF/"), .otra)
        XCTAssertEqual(p("https://www.tiktok.com/login"), .otra)
    }

    func testTramo() {
        var t = Tramo(totalMs: 30_000)
        t.moverFin(a: 20_000)
        XCTAssertEqual([t.inicio, t.fin], [10_100, 20_000])
        t.moverInicio(a: 25_000)
        XCTAssertEqual([t.inicio, t.fin], [19_500, 20_000])
        t.mover(a: 40_000)
        XCTAssertEqual([t.inicio, t.fin], [29_500, 30_000])
    }

    // MARK: - Ayudas

    /// Copia para revisarla fuera, con `TEST_RUNNER_SALIDA=/carpeta xcodebuild test …`.
    private func dejar(_ datos: Data, _ nombre: String) throws {
        guard let salida = ProcessInfo.processInfo.environment["SALIDA"] else { return }
        try datos.write(to: URL(fileURLWithPath: salida).appendingPathComponent(nombre))
    }

    private func duracionOpus(_ d: Data) -> Double {
        let b = [UInt8](d), ultima = d.range(of: Data("OggS".utf8), options: .backwards)!.lowerBound
        let fin = (0..<8).reduce(0) { $0 | Int(b[ultima + 6 + $1]) << (8 * $1) }
        return Double(fin - (Int(b[38]) | Int(b[39]) << 8)) / 48_000
    }

    /// Video vertical de 360 × 640 a 30 cuadros por segundo, con un tono desde el segundo 1.
    private func crearVideo(segundos: Int, quieto: Bool) async throws -> URL {
        let url = carpeta.appendingPathComponent(UUID().uuidString + ".mp4")
        let w = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 360, AVVideoHeightKey: 640])
        let pegar = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 360, kCVPixelBufferHeightKey as String: 640])
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2])
        w.add(v); w.add(a)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)

        let formato = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 2, interleaved: true)!
        var cuadro = 0, bloque = 0
        while cuadro < segundos * 30 || bloque < segundos * 10 {
            var espera = true
            if cuadro < segundos * 30, v.isReadyForMoreMediaData {
                var b: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pegar.pixelBufferPool!, &b)
                CVPixelBufferLockBaseAddress(b!, [])
                let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: 360, height: 640, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!),
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                c.setFillColor(UIColor.orange.cgColor); c.fill(CGRect(x: 0, y: 0, width: 360, height: 640))
                c.setFillColor(UIColor.blue.cgColor); c.fill(CGRect(x: quieto ? 100 : cuadro * 7 % 300, y: 200, width: 90, height: 90))
                CVPixelBufferUnlockBaseAddress(b!, [])
                pegar.append(b!, withPresentationTime: CMTime(value: CMTimeValue(cuadro), timescale: 30))
                cuadro += 1; espera = false
                if cuadro == segundos * 30 { v.markAsFinished() }
            }
            if bloque < segundos * 10, a.isReadyForMoreMediaData {
                let n = 4410, pcm = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: 4410)!
                pcm.frameLength = 4410
                for i in 0..<n {
                    let m = bloque * n + i, valor = m < 44_100 ? 0 : Int16(12_000 * sin(Double(m) * 2 * .pi * 440 / 44_100))
                    pcm.int16ChannelData![0][2 * i] = valor; pcm.int16ChannelData![0][2 * i + 1] = valor
                }
                var s: CMSampleBuffer?
                var t = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100), presentationTimeStamp: CMTime(value: CMTimeValue(bloque * n), timescale: 44_100), decodeTimeStamp: .invalid)
                CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: formato.formatDescription,
                                     sampleCount: n, sampleTimingEntryCount: 1, sampleTimingArray: &t, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &s)
                CMSampleBufferSetDataBufferFromAudioBufferList(s!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
                a.append(s!)
                bloque += 1; espera = false
                if bloque == segundos * 10 { a.markAsFinished() }
            }
            if espera { await esperar(ms: 5) }
        }
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed)
        return url
    }
}
