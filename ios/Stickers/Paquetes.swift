import UIKit

/// WhatsApp no deja mezclar stickers fijos y animados, así que hay un paquete de cada tipo.
enum Tipo: String, CaseIterable, Identifiable {
    case animados, fijos
    var id: String { rawValue }
    var titulo: String { self == .animados ? "Con movimiento" : "Imagen fija" }
    var nombre: String { self == .animados ? "Mis stickers animados" : "Mis stickers" }
}

struct Sticker: Codable, Identifiable, Equatable {
    let id: String
    let conSonido: Bool
    var imagen: String { id + ".webp" }
    var opus: String { id + ".opus" }
    var m4a: String { id + ".m4a" }
}

/// Los dos paquetes guardados en el iPhone.
@MainActor
final class Paquetes: ObservableObject {
    static let minimo = 3, maximo = 30
    @Published private(set) var stickers: [Tipo: [Sticker]] = [:]
    private let raiz: URL

    init(raiz: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("paquetes")) {
        self.raiz = raiz
        for t in Tipo.allCases {
            guard let datos = try? Data(contentsOf: archivo("paquete.json", t)) else { continue }
            stickers[t] = try? JSONDecoder().decode([Sticker].self, from: datos)
        }
    }

    func lista(_ t: Tipo) -> [Sticker] { stickers[t] ?? [] }
    func archivo(_ nombre: String, _ t: Tipo) -> URL { raiz.appendingPathComponent(t.rawValue).appendingPathComponent(nombre) }

    func anadir(_ t: Tipo, webp: Data, sonido: [Int16]?) throws {
        var l = lista(t)
        guard l.count < Self.maximo else { throw Fallo("El paquete ya tiene 30 stickers. Borra alguno") }
        try FileManager.default.createDirectory(at: raiz.appendingPathComponent(t.rawValue), withIntermediateDirectories: true)
        let s = Sticker(id: UUID().uuidString, conSonido: sonido != nil)
        try webp.write(to: archivo(s.imagen, t))
        if let sonido {
            try Sonido.opus(sonido).write(to: archivo(s.opus, t))
            try Sonido.guardarM4a(sonido, en: archivo(s.m4a, t))
        }
        l.append(s)
        try guardar(l, t)
    }

    func borrar(_ s: Sticker, _ t: Tipo) throws {
        try guardar(lista(t).filter { $0 != s }, t)
        for n in [s.imagen, s.opus, s.m4a] { try? FileManager.default.removeItem(at: archivo(n, t)) }
    }

    private func guardar(_ l: [Sticker], _ t: Tipo) throws {
        try JSONEncoder().encode(l).write(to: archivo("paquete.json", t), options: .atomic)
        stickers[t] = l
    }

    // MARK: - WhatsApp

    /// Lo que espera WhatsApp: https://github.com/WhatsApp/stickers/tree/main/iOS
    func paraWhatsApp(_ t: Tipo) throws -> Data {
        let l = lista(t)
        guard let primero = l.first, let foto = UIImage(contentsOfFile: archivo(primero.imagen, t).path) else {
            throw Fallo("El paquete está vacío")
        }
        let formato = UIGraphicsImageRendererFormat()
        formato.scale = 1
        let lado = CGSize(width: 96, height: 96)
        let icono = UIGraphicsImageRenderer(size: lado, format: formato).pngData { _ in foto.draw(in: CGRect(origin: .zero, size: lado)) }
        var json: [String: Any] = [
            "identifier": "io.github.metlxero.stickers.\(t.rawValue)", "name": t.nombre, "publisher": "Stickers",
            "tray_image": icono.base64EncodedString(),
            "stickers": try l.map { s in
                var x = ["image_data": try Data(contentsOf: archivo(s.imagen, t)).base64EncodedString()]
                if s.conSonido { x["sound_data"] = try Data(contentsOf: archivo(s.opus, t)).base64EncodedString() }
                return x
            }]
        if t == .animados { json["animated_sticker_pack"] = true }
        return try JSONSerialization.data(withJSONObject: json)
    }

    func pasarAWhatsApp(_ t: Tipo) throws {
        let app = URL(string: "whatsapp://stickerPack")!
        guard UIApplication.shared.canOpenURL(app) else { throw Fallo("WhatsApp no está instalado en este iPhone") }
        UIPasteboard.general.setItems([["net.whatsapp.third-party.sticker-pack": try paraWhatsApp(t)]],
                                      options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 60)])
        UIApplication.shared.open(app)
    }
}
