import SwiftUI
import WebKit

enum Enlace {
    private static let patron = try! NSRegularExpression(
        pattern: #"(?:^|[\s(:«"'])(?:https?://)?((?:[a-z0-9-]+\.)*tiktok\.com/[^\s"<>]+)"#, options: .caseInsensitive)

    /// El primer enlace de TikTok de un texto, o nil.
    static func en(_ texto: String?) -> URL? {
        guard let texto, let m = patron.firstMatch(in: texto, range: NSRange(texto.startIndex..., in: texto)),
              let r = Range(m.range(at: 1), in: texto) else { return nil }
        return URL(string: "https://" + texto[r])
    }
}

/// Abre el enlace en una página web normal y descarga de ella el video.
/// Si TikTok pide aceptar algo o comprobar que hay una persona, se responde ahí mismo.
struct PantallaEnlace: View {
    let enlace: URL
    let alTerminar: (Archivo) -> Void
    @Environment(\.dismiss) private var cerrar
    @StateObject private var pagina = Pagina()

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Text(pagina.estado).font(.subheadline).multilineTextAlignment(.center)
                    if let p = pagina.progreso { ProgressView(p).labelsHidden() } else if !pagina.fallo { ProgressView() }
                }
                .frame(maxWidth: .infinity).padding()
                Web(vista: pagina.web)
            }
            .navigationTitle("Enlace de TikTok")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { cerrar() } } }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled()
        .task {
            pagina.alTerminar = { alTerminar($0); cerrar() }
            await pagina.abrir(enlace)
        }
        .onDisappear { pagina.cancelar() }
    }

    private struct Web: UIViewRepresentable {
        let vista: WKWebView
        func makeUIView(context: Context) -> WKWebView { vista }
        func updateUIView(_ v: WKWebView, context: Context) {}
    }
}

@MainActor
final class Pagina: NSObject, ObservableObject, WKNavigationDelegate, WKDownloadDelegate {
    @Published private(set) var estado = "Abriendo el enlace…"
    @Published private(set) var progreso: Progress?
    @Published private(set) var fallo = false
    var alTerminar: ((Archivo) -> Void)?
    let web: WKWebView
    private var descarga: WKDownload?
    private var destino: URL?

    /// `currentSrc` está vacío hasta que el video empieza a cargarse.
    private static let buscar = """
        [...document.querySelectorAll('video')].map(v => v.currentSrc || v.src).find(u => u.startsWith('https:')) || ''
        """

    override init() {
        let c = WKWebViewConfiguration()
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.allowsInlineMediaPlayback = true
        web = WKWebView(frame: .zero, configuration: c)
        super.init()
        web.navigationDelegate = self
    }

    func abrir(_ enlace: URL) async {
        web.load(URLRequest(url: enlace))
        for vuelta in 0... {
            await esperar(ms: 500)
            if Task.isCancelled || fallo { return }
            if vuelta == 30 { estado = "El video tarda en aparecer. Si la página pide algo, respóndelo aquí abajo." }
            // El primer video de la página es el del enlace; los demás son recomendaciones
            guard let r = try? await web.evaluateJavaScript(Self.buscar) as? String,
                  let video = URL(string: r), video.scheme == "https" else { continue }
            return await descargar(video)
        }
    }

    private func descargar(_ video: URL) async {
        estado = "Descargando el video…"
        var pedido = URLRequest(url: video)
        pedido.setValue("https://www.tiktok.com/", forHTTPHeaderField: "Referer")
        let d = await web.startDownload(using: pedido)
        d.delegate = self
        descarga = d
        progreso = d.progress
    }

    func cancelar() {
        fallo = true
        web.stopLoading()
        descarga?.cancel()
        descarga = nil
    }

    private func fallar(_ texto: String) {
        guard !fallo else { return }
        fallo = true
        progreso = nil
        estado = texto
    }

    // MARK: - Navegación

    /// TikTok intenta abrir su propia app: aquí solo interesan las páginas web.
    func webView(_ webView: WKWebView, decidePolicyFor accion: WKNavigationAction) async -> WKNavigationActionPolicy {
        ["https", "http", "about", "blob"].contains(accion.request.url?.scheme) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code != NSURLErrorCancelled { fallar("No se pudo abrir TikTok. Revisa tu conexión a internet.") }
    }

    // MARK: - Descarga

    func download(_ download: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename: String) async -> URL? {
        let codigo = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(codigo), r.mimeType?.hasPrefix("video/") == true, r.expectedContentLength <= 100 << 20 else {
            fallar("TikTok no dejó descargar ese video. Guárdalo desde TikTok y elígelo en Fotos.")
            return nil
        }
        destino = try? Archivo.sitio(para: "tiktok.mp4")
        return destino
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard !fallo, let destino else { return }
        alTerminar?(Archivo(propio: destino, esVideo: true))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        fallar("Se cortó la descarga. Inténtalo otra vez.")
    }
}
