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

    enum Pagina { case video, fotos, sinVideo, otra }

    /// Un enlace vencido lleva a la portada, donde el primer video es de cualquiera: ese no se descarga.
    static func pagina(_ url: URL?) -> Pagina {
        guard let ruta = url?.path, !ruta.isEmpty else { return url?.host?.hasSuffix("tiktok.com") == true ? .sinVideo : .otra }
        func es(_ p: String) -> Bool { ruta.range(of: p, options: .regularExpression) != nil }
        if es(#"/(video|v)/\d+"#) { return .video }
        if es(#"/photo/\d+"#) { return .fotos }
        return es(#"^/(@[^/]+/?|foryou/?|explore/?)?$"#) ? .sinVideo : .otra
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
                    if pagina.fallo { Button("Reintentar") { Task { await pagina.abrir(enlace) } }.buttonStyle(.bordered) }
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
    private var enlace: URL?
    private var intentos = 0
    private var cerrada = false

    /// El primer video de la página es el del enlace; los demás son recomendaciones.
    /// Según el iPhone y la versión de la página, la dirección está en la etiqueta o en los datos.
    private static let buscar = """
        (() => {
            const vale = u => typeof u === 'string' && u.startsWith('https:');
            for (const v of document.querySelectorAll('video')) {
                const u = [v.currentSrc, v.src, ...[...v.querySelectorAll('source')].map(s => s.src)].find(vale);
                if (u) return u;
            }
            try {
                const d = JSON.parse(document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__').textContent).__DEFAULT_SCOPE__;
                const v = d['webapp.video-detail'].itemInfo.itemStruct.video;
                const u = [v.playAddr, v.downloadAddr].find(vale);
                if (u) return u;
            } catch (e) {}
            return '';
        })()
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
        self.enlace = enlace
        intentos = 0
        fallo = false
        await cargar()
    }

    private func cargar() async {
        guard let enlace else { return }
        intentos += 1
        let este = intentos
        estado = "Abriendo el enlace…"
        progreso = nil
        web.load(URLRequest(url: enlace))
        var sinVideo = 0
        for vuelta in 0... {
            await esperar(ms: 250)
            if Task.isCancelled || cerrada || fallo || este != intentos { return }
            if vuelta == 60 { estado = "El video no aparece. Si la página pide algo, respóndelo aquí abajo. Si dice que no está disponible, guárdalo desde TikTok y elígelo en Fotos." }
            switch Enlace.pagina(web.url) {
            case .video: break
            case .fotos: return fallar("Ese enlace es de fotos, no de un video. Guárdalas desde TikTok y elígelas en Fotos.")
            case .sinVideo:
                // Dos segundos de margen, por si la página aún está cambiando de dirección
                sinVideo = web.isLoading ? 0 : sinVideo + 1
                if sinVideo > 8 { return fallar("Ese enlace no lleva a un video: puede que haya vencido. Copia el enlace otra vez en TikTok.") }
                continue
            case .otra: continue
            }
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
        guard !cerrada else { _ = await d.cancel(); return }
        d.delegate = self
        descarga = d
        progreso = d.progress
    }

    func cancelar() {
        cerrada = true
        web.stopLoading()
        descarga?.cancel()
        descarga = nil
    }

    /// La dirección del video caduca: abrir la página otra vez da una nueva.
    private func reintentar(o texto: String) {
        descarga = nil
        guard intentos < 2 else { return fallar(texto) }
        Task { await cargar() }
    }

    private func fallar(_ texto: String) {
        guard !fallo, !cerrada else { return }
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

    /// iOS cierra la página si falta memoria.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if descarga == nil { reintentar(o: "La página de TikTok se cerró. Inténtalo otra vez.") }
    }

    // MARK: - Descarga

    func download(_ download: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename: String) async -> URL? {
        let codigo = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(codigo), r.mimeType?.hasPrefix("video/") == true, r.expectedContentLength <= 100 << 20 else {
            reintentar(o: "TikTok no dejó descargar ese video. Guárdalo desde TikTok y elígelo en Fotos.")
            return nil
        }
        destino = try? Archivo.sitio(para: "tiktok.mp4")
        return destino
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard !cerrada, download === descarga, let destino else { return }
        alTerminar?(Archivo(propio: destino, esVideo: true))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard download === descarga else { return }   // ya se está reintentando
        reintentar(o: "Se cortó la descarga. Inténtalo otra vez.")
    }
}
