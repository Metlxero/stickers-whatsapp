import AVFoundation

/// Recorta el sonido y lo guarda como Ogg Opus mono, el formato que recomienda WhatsApp.
enum Sonido {
    static let hz = 48_000.0
    private static let muestrasPorPaquete = 960   // 20 ms

    static func tiene(_ url: URL) async -> Bool {
        let pistas = try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        return pistas?.isEmpty == false
    }

    /// Sonido mono a 48 kHz del fragmento, con el volumen nivelado.
    static func leer(_ url: URL, inicioMs: Int, finMs: Int) async throws -> [Int16] {
        let archivo = AVURLAsset(url: url)
        guard let pista = try await archivo.loadTracks(withMediaType: .audio).first else { throw Fallo("No tiene sonido") }
        let lector = try AVAssetReader(asset: archivo)
        let inicio = Conversor.tiempo(inicioMs)
        lector.timeRange = CMTimeRange(start: inicio, end: Conversor.tiempo(finMs))
        let salida = AVAssetReaderTrackOutput(track: pista, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: hz, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        guard lector.canAdd(salida) else { throw Fallo("Ese sonido no se puede leer") }
        lector.add(salida)
        guard lector.startReading() else { throw Fallo("Ese sonido no se puede leer") }

        var pcm = [Int16](repeating: 0, count: (finMs - inicioMs) * Int(hz) / 1000)
        var escritas = 0
        while let trozo = salida.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let bloque = CMSampleBufferGetDataBuffer(trozo) else { continue }
            var muestras = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(bloque) / 2)
            CMBlockBufferCopyDataBytes(bloque, atOffset: 0, dataLength: muestras.count * 2, destination: &muestras)
            let desde = Int(((CMSampleBufferGetPresentationTimeStamp(trozo) - inicio).seconds * hz).rounded())
            for (i, v) in muestras.enumerated() where pcm.indices.contains(desde + i) {
                pcm[desde + i] = v
                escritas = max(escritas, desde + i + 1)
            }
        }
        guard lector.status == .completed else { throw Fallo("Ese sonido no se puede leer") }
        guard escritas > 0 else { throw Fallo("Ese fragmento no tiene sonido") }
        pcm.removeLast(pcm.count - escritas)

        // Sube los sonidos flojos, sin pasar del triple de su volumen
        let pico = pcm.reduce(1) { max($0, abs(Int($1))) }
        let ganancia = min(3, 29_000 / Double(pico))
        return pcm.map { Int16((Double($0) * ganancia).rounded()) }
    }

    /// Copia para escuchar dentro de la app: iOS no reproduce Ogg en todas sus versiones.
    static func guardarM4a(_ pcm: [Int16], en destino: URL) throws {
        let archivo = try AVAudioFile(forWriting: destino, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: hz, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000],
            commonFormat: .pcmFormatInt16, interleaved: true)
        try archivo.write(from: buffer(pcm))
    }

    static func opus(_ pcm: [Int16]) throws -> Data {
        let fallo = Fallo("No se pudo guardar el sonido")
        var tipo = AudioStreamBasicDescription(
            mSampleRate: hz, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(muestrasPorPaquete), mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        // El silencio del final empuja las últimas muestras fuera del códec
        let entrada = try buffer(pcm + [Int16](repeating: 0, count: muestrasPorPaquete * 3))
        guard let formato = AVAudioFormat(streamDescription: &tipo),
              let conversor = AVAudioConverter(from: entrada.format, to: formato) else { throw fallo }
        conversor.bitRate = 48_000

        var paquetes: [Data] = []
        var entregado = false
        while true {
            let salida = AVAudioCompressedBuffer(format: formato, packetCapacity: 50, maximumPacketSize: conversor.maximumOutputPacketSize)
            var error: NSError?
            let estado = conversor.convert(to: salida, error: &error) { _, aviso in
                aviso.pointee = entregado ? .endOfStream : .haveData
                defer { entregado = true }
                return entregado ? nil : entrada
            }
            if estado == .error { throw fallo }
            if let partes = salida.packetDescriptions {
                for i in 0..<Int(salida.packetCount) {
                    paquetes.append(Data(bytes: salida.data + Int(partes[i].mStartOffset), count: Int(partes[i].mDataByteSize)))
                }
            }
            if estado == .endOfStream || salida.packetCount == 0 { break }
        }
        let retardo = Int(conversor.primeInfo.leadingFrames)
        let total = pcm.count + retardo
        let necesarios = (total + muestrasPorPaquete - 1) / muestrasPorPaquete
        guard paquetes.count >= necesarios else { throw fallo }
        return ogg(Array(paquetes.prefix(necesarios)), retardo: retardo, total: total)
    }

    private static func buffer(_ pcm: [Int16]) throws -> AVAudioPCMBuffer {
        guard let formato = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: hz, channels: 1, interleaved: true),
              let b = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: AVAudioFrameCount(pcm.count)) else {
            throw Fallo("No se pudo preparar el sonido")
        }
        b.frameLength = b.frameCapacity
        pcm.withUnsafeBufferPointer { b.int16ChannelData![0].update(from: $0.baseAddress!, count: pcm.count) }
        return b
    }

    // MARK: - Ogg

    private static func ogg(_ paquetes: [Data], retardo: Int, total: Int) -> Data {
        var archivo = Data()
        var cabeza = Data("OpusHead".utf8) + [1, 1]
        cabeza.poner(UInt16(retardo))
        cabeza.poner(UInt32(hz))
        cabeza += [0, 0, 0]
        pagina(&archivo, marcas: 2, posicion: 0, numero: 0, [cabeza])
        var notas = Data("OpusTags".utf8)
        notas.poner(UInt32(8))
        notas += Data("Stickers".utf8)
        notas.poner(UInt32(0))
        pagina(&archivo, marcas: 0, posicion: 0, numero: 1, [notas])

        var numero = 2, muestras = 0
        var pendientes: [Data] = []
        for (i, p) in paquetes.enumerated() {
            pendientes.append(p)
            muestras += muestrasPorPaquete
            let fin = i == paquetes.count - 1
            // Una página admite 255 segmentos y cada paquete ocupa como mucho 6
            guard fin || pendientes.count == 40 else { continue }
            pagina(&archivo, marcas: fin ? 4 : 0, posicion: fin ? total : muestras, numero: numero, pendientes)
            numero += 1
            pendientes = []
        }
        return archivo
    }

    private static func pagina(_ archivo: inout Data, marcas: UInt8, posicion: Int, numero: Int, _ paquetes: [Data]) {
        let segmentos = paquetes.flatMap { [UInt8](repeating: 255, count: $0.count / 255) + [UInt8($0.count % 255)] }
        var p = Data("OggS".utf8) + [0, marcas]
        p.poner(UInt64(posicion))
        p.poner(UInt32(1))
        p.poner(UInt32(numero))
        p.poner(UInt32(0))
        p.append(UInt8(segmentos.count))
        p += segmentos
        for x in paquetes { p += x }
        var crc: UInt32 = 0
        for b in p { crc = crc << 8 ^ tabla[Int(crc >> 24 ^ UInt32(b))] }
        withUnsafeBytes(of: crc.littleEndian) { p.replaceSubrange(22..<26, with: $0) }
        archivo += p
    }

    private static let tabla: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i) << 24) { r, _ in r & 0x8000_0000 != 0 ? r << 1 ^ 0x04C1_1DB7 : r << 1 }
    }
}

private extension Data {
    mutating func poner<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}
