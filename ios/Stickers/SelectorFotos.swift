import PhotosUI
import SwiftUI

/// Selector de Fotos de Apple: la app solo recibe lo que se elige.
struct SelectorFotos: UIViewControllerRepresentable {
    let filtro: PHPickerFilter
    @Binding var elegido: NSItemProvider?
    @Environment(\.dismiss) private var cerrar

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var c = PHPickerConfiguration()
        c.filter = filtro
        c.preferredAssetRepresentationMode = .current
        let v = PHPickerViewController(configuration: c)
        v.delegate = context.coordinator
        return v
    }

    func updateUIViewController(_ v: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinador { Coordinador(padre: self) }

    final class Coordinador: NSObject, PHPickerViewControllerDelegate {
        let padre: SelectorFotos
        init(padre: SelectorFotos) { self.padre = padre }

        func picker(_ picker: PHPickerViewController, didFinishPicking r: [PHPickerResult]) {
            padre.elegido = r.first?.itemProvider
            padre.cerrar()
        }
    }
}

/// Copia propia de lo que se elige en Fotos o en Archivos.
struct Archivo: Identifiable {
    let url: URL
    let esVideo: Bool
    var id: URL { url }

    init(copiando original: URL, esVideo: Bool) throws {
        url = try Self.sitio(para: original.lastPathComponent)
        self.esVideo = esVideo
        try FileManager.default.copyItem(at: original, to: url)
    }

    /// Archivo que ya está en la carpeta de la app.
    init(propio url: URL, esVideo: Bool) {
        self.url = url
        self.esVideo = esVideo
    }

    /// Archivo elegido fuera de la app, que pide permiso para leerse.
    init(ajeno original: URL) throws {
        let permiso = original.startAccessingSecurityScopedResource()
        defer { if permiso { original.stopAccessingSecurityScopedResource() } }
        let tipo = UTType(filenameExtension: original.pathExtension)
        try self.init(copiando: original, esVideo: tipo?.conforms(to: .movie) == true)
    }

    static func deFotos(_ p: NSItemProvider) async throws -> Archivo {
        let esVideo = p.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
        return try await withCheckedThrowingContinuation { c in
            p.loadFileRepresentation(forTypeIdentifier: (esVideo ? UTType.movie : .image).identifier) { url, error in
                // El archivo original desaparece al salir de aquí
                c.resume(with: Result {
                    guard let url else { throw error ?? Fallo("No se pudo leer") }
                    return try Archivo(copiando: url, esVideo: esVideo)
                })
            }
        }
    }

    private static let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("elegidos")

    static func sitio(para nombre: String) throws -> URL {
        let nueva = carpeta.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: nueva, withIntermediateDirectories: true)
        return nueva.appendingPathComponent(nombre)
    }

    static func borrarCopias() { try? FileManager.default.removeItem(at: carpeta) }
}

func esperar(ms: Int) async { try? await Task.sleep(nanoseconds: UInt64(max(0, ms)) * 1_000_000) }
