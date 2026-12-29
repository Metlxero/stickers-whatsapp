import UIKit

struct Sticker: Codable, Identifiable, Equatable {
    let id: String
    let conSonido: Bool
    var imagen: String { id + ".webp" }
    var opus: String { id + ".opus" }
    var m4a: String { id + ".m4a" }
}

/// WhatsApp no deja mezclar stickers fijos y animados: cada paquete es de un solo tipo.
struct Paquete: Codable, Identifiable, Equatable {
    let id: String
    var nombre: String
    let animado: Bool
    var stickers: [Sticker] = []

    /// Los que ya creaba la app antes de poder ponerles nombre. Su id no cambia para que WhatsApp los reconozca.
    static let animados = Paquete(id: "animados", nombre: "Mis stickers animados", animado: true)
    static let fijos = Paquete(id: "fijos", nombre: "Mis stickers", animado: false)

    static func nuevo(_ nombre: String, animado: Bool) -> Paquete {
        Paquete(id: "p\(Int(Date().timeIntervalSince1970 * 1000))", nombre: nombre, animado: animado)
    }
}

/// Los paquetes guardados en el iPhone.
@MainActor
final class Paquetes: ObservableObject {
    static let minimo = 3, maximo = 30, largoNombre = 60
    @Published private(set) var todos: [Paquete] = []
    private let raiz: URL
    private let ajustes: UserDefaults

    init(raiz: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("paquetes"),
         ajustes: UserDefaults = .standard) {
        self.raiz = raiz
        self.ajustes = ajustes
        let carpetas = (try? FileManager.default.contentsOfDirectory(atPath: raiz.path)) ?? []
        for id in carpetas {
            guard let datos = try? Data(contentsOf: raiz.appendingPathComponent(id).appendingPathComponent("paquete.json")) else { continue }
            if let p = try? JSONDecoder().decode(Paquete.self, from: datos), p.id == id {
                todos.append(p)
            } else if var p = [Paquete.animados, .fijos].first(where: { $0.id == id }),
                      let l = try? JSONDecoder().decode([Sticker].self, from: datos) {   // hasta la versión 1.1
                p.stickers = l
                todos.append(p)
            }
        }
        ordenar()
    }

    /// Primero los de siempre y después los nuevos, en el orden en que se crearon.
    private func ordenar() {
        func puesto(_ p: Paquete) -> String { p.id == Paquete.animados.id ? "0" : p.id == Paquete.fijos.id ? "1" : p.id }
        todos.sort { puesto($0) < puesto($1) }
    }

    func paquete(_ id: String) -> Paquete? { todos.first { $0.id == id } }
    func archivo(_ nombre: String, _ id: String) -> URL { raiz.appendingPathComponent(id).appendingPathComponent(nombre) }

    /// Donde puede ir un sticker de este tipo.
    func opciones(animado: Bool) -> [Paquete] {
        let l = todos.filter { $0.animado == animado }
        return l.isEmpty ? [animado ? .animados : .fijos] : l
    }

    /// El último que se usó de este tipo.
    func ultimo(animado: Bool) -> Paquete {
        let l = opciones(animado: animado), id = ajustes.string(forKey: "ultimo-\(animado)")
        return l.first { $0.id == id } ?? l[0]
    }

    /// Devuelve el nombre sin espacios de más, o por qué no vale.
    func revisar(nombre: String, animado: Bool, menos id: String? = nil) throws -> String {
        let n = nombre.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !n.isEmpty else { throw Fallo("Escribe un nombre") }
        guard n.count <= Self.largoNombre else { throw Fallo("El nombre es demasiado largo") }
        guard !todos.contains(where: { $0.animado == animado && $0.id != id && $0.nombre.localizedCaseInsensitiveCompare(n) == .orderedSame })
        else { throw Fallo("Ya tienes un paquete con ese nombre") }
        return n
    }

    func anadir(a destino: Paquete, webp: Data, sonido: [Int16]?) throws {
        var p = paquete(destino.id) ?? destino
        guard p.stickers.count < Self.maximo else { throw Fallo("Ese paquete ya tiene 30 stickers. Elige otro o crea uno nuevo") }
        try FileManager.default.createDirectory(at: raiz.appendingPathComponent(p.id), withIntermediateDirectories: true)
        let s = Sticker(id: UUID().uuidString, conSonido: sonido != nil)
        try webp.write(to: archivo(s.imagen, p.id))
        if let sonido {
            try Sonido.opus(sonido).write(to: archivo(s.opus, p.id))
            try Sonido.guardarM4a(sonido, en: archivo(s.m4a, p.id))
        }
        p.stickers.append(s)
        try guardar(p)
        ajustes.set(p.id, forKey: "ultimo-\(p.animado)")
    }

    func borrar(_ s: Sticker, de id: String) throws {
        guard var p = paquete(id) else { return }
        p.stickers.removeAll { $0 == s }
        if p.stickers.isEmpty { return try borrarPaquete(id) }
        try guardar(p)
        for n in [s.imagen, s.opus, s.m4a] { try? FileManager.default.removeItem(at: archivo(n, id)) }
    }

    func renombrar(_ id: String, _ nombre: String) throws {
        guard var p = paquete(id) else { return }
        p.nombre = try revisar(nombre: nombre, animado: p.animado, menos: id)
        try guardar(p)
    }

    func borrarPaquete(_ id: String) throws {
        guard paquete(id) != nil else { return }
        try FileManager.default.removeItem(at: raiz.appendingPathComponent(id))
        todos.removeAll { $0.id == id }
    }

    private func guardar(_ p: Paquete) throws {
        try JSONEncoder().encode(p).write(to: archivo("paquete.json", p.id), options: .atomic)
        if let i = todos.firstIndex(where: { $0.id == p.id }) { todos[i] = p } else { todos.append(p); ordenar() }
    }

    // MARK: - WhatsApp

    /// Lo que espera WhatsApp: https://github.com/WhatsApp/stickers/tree/main/iOS
    func paraWhatsApp(_ p: Paquete) throws -> Data {
        let l = p.stickers
        guard let primero = l.first, let foto = UIImage(contentsOfFile: archivo(primero.imagen, p.id).path) else {
            throw Fallo("El paquete está vacío")
        }
        let formato = UIGraphicsImageRendererFormat()
        formato.scale = 1
        let lado = CGSize(width: 96, height: 96)
        let icono = UIGraphicsImageRenderer(size: lado, format: formato).pngData { _ in foto.draw(in: CGRect(origin: .zero, size: lado)) }
        var json: [String: Any] = [
            "identifier": "io.github.metlxero.stickers.\(p.id)", "name": p.nombre, "publisher": "Stickers",
            "tray_image": icono.base64EncodedString(),
            "stickers": try l.map { s in
                var x = ["image_data": try Data(contentsOf: archivo(s.imagen, p.id)).base64EncodedString()]
                if s.conSonido { x["sound_data"] = try Data(contentsOf: archivo(s.opus, p.id)).base64EncodedString() }
                return x
            }]
        if p.animado { json["animated_sticker_pack"] = true }
        return try JSONSerialization.data(withJSONObject: json)
    }

    func pasarAWhatsApp(_ p: Paquete) throws {
        let app = URL(string: "whatsapp://stickerPack")!
        guard UIApplication.shared.canOpenURL(app) else { throw Fallo("WhatsApp no está instalado en este iPhone") }
        UIPasteboard.general.setItems([["net.whatsapp.third-party.sticker-pack": try paraWhatsApp(p)]],
                                      options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 60)])
        UIApplication.shared.open(app)
    }
}
