import AVFoundation
import SwiftUI

/// Fragmento elegido, en milisegundos, de hasta 9,9 segundos.
struct Tramo: Equatable {
    let total: Int
    private(set) var inicio = 0
    private(set) var fin: Int
    private var minimo: Int { min(500, total) }

    init(totalMs: Int) {
        total = max(1, totalMs)
        fin = min(total, Conversor.maxMs)
    }

    mutating func moverInicio(a ms: Int) {
        inicio = max(0, min(fin - minimo, ms))
        fin = min(fin, inicio + Conversor.maxMs)
    }

    mutating func moverFin(a ms: Int) {
        fin = min(total, max(inicio + minimo, ms))
        inicio = max(inicio, fin - Conversor.maxMs)
    }

    mutating func mover(a ms: Int) {
        let largo = fin - inicio
        inicio = max(0, min(total - largo, ms))
        fin = inicio + largo
    }
}

/// Barra con dos tiradores para elegir el inicio y el final.
struct VistaTramo: View {
    @Binding var tramo: Tramo
    let alSoltar: () -> Void
    private enum Parte { case inicio, fin, todo }
    @State private var agarre: (parte: Parte, antes: Tramo)?
    private let margen: CGFloat = 14

    var body: some View {
        VStack(spacing: 0) {
            Text("Del segundo \(segundos(tramo.inicio)) al \(segundos(tramo.fin)) (dura \(segundos(tramo.fin - tramo.inicio)))")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
            GeometryReader { g in
                let util = max(1, g.size.width - 2 * margen), y = g.size.height / 2
                let x = { (ms: Int) in margen + util * CGFloat(ms) / CGFloat(tramo.total) }
                ZStack(alignment: .topLeading) {
                    Capsule().fill(Color(.systemGray4)).frame(width: util, height: 6).position(x: g.size.width / 2, y: y)
                    Capsule().fill(.tint).frame(width: x(tramo.fin) - x(tramo.inicio), height: 6)
                        .position(x: (x(tramo.inicio) + x(tramo.fin)) / 2, y: y)
                    ForEach([tramo.inicio, tramo.fin], id: \.self) { ms in
                        Circle().fill(.tint).frame(width: 26, height: 26).position(x: x(ms), y: y)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    if agarre == nil {
                        let a = abs(d.startLocation.x - x(tramo.inicio)), b = abs(d.startLocation.x - x(tramo.fin))
                        agarre = (a < 28 && a <= b ? .inicio : b < 28 ? .fin : .todo, tramo)
                    }
                    guard let agarre else { return }
                    let cambio = Int(d.translation.width / util * CGFloat(tramo.total))
                    var t = agarre.antes
                    switch agarre.parte {
                    case .inicio: t.moverInicio(a: t.inicio + cambio)
                    case .fin: t.moverFin(a: t.fin + cambio)
                    case .todo: t.mover(a: t.inicio + cambio)
                    }
                    tramo = t
                }.onEnded { _ in agarre = nil; alSoltar() })
            }
            .frame(height: 48)
        }
        .accessibilityRepresentation {
            deslizador("Inicio del fragmento", tramo.inicio) { tramo.moverInicio(a: $0) }
            deslizador("Final del fragmento", tramo.fin) { tramo.moverFin(a: $0) }
        }
    }

    private func deslizador(_ nombre: String, _ ms: Int, _ mover: @escaping (Int) -> Void) -> some View {
        Slider(value: Binding(get: { Double(ms) }, set: { mover(Int($0)); alSoltar() }), in: 0...Double(tramo.total), step: 100) { Text(nombre) }
            .accessibilityValue("Segundo \(segundos(ms))")
    }

    private func segundos(_ ms: Int) -> String { (Double(ms) / 1000).formatted(.number.precision(.fractionLength(1))) }
}

extension CGRect {
    static func cuadrado(en imagen: CGImage) -> CGRect {
        let w = CGFloat(imagen.width), h = CGFloat(imagen.height), lado = min(w, h)
        return CGRect(x: (1 - lado / w) / 2, y: (1 - lado / h) / 2, width: lado / w, height: lado / h)
    }
}

/// Muestra la imagen y deja recortarla arrastrando los bordes, las esquinas o el centro.
struct VistaRecorte: View {
    let imagen: CGImage
    var video: AVPlayer?
    @Binding var recorte: CGRect
    private struct Agarre { var izq = false, der = false, arr = false, aba = false; let antes: CGRect }
    @State private var agarre: Agarre?
    private let minimo: CGFloat = 0.1

    var body: some View {
        GeometryReader { g in
            let w = CGFloat(imagen.width), h = CGFloat(imagen.height)
            let escala = min((g.size.width - 28) / w, (g.size.height - 28) / h)
            let marco = CGRect(x: (g.size.width - w * escala) / 2, y: (g.size.height - h * escala) / 2, width: w * escala, height: h * escala)
            let r = CGRect(x: marco.minX + recorte.minX * marco.width, y: marco.minY + recorte.minY * marco.height,
                           width: recorte.width * marco.width, height: recorte.height * marco.height)
            ZStack(alignment: .topLeading) {
                Image(decorative: imagen, scale: 1).resizable().frame(width: marco.width, height: marco.height)
                    .position(x: marco.midX, y: marco.midY)
                if let video {
                    VistaVideo(reproductor: video).frame(width: marco.width, height: marco.height).position(x: marco.midX, y: marco.midY)
                }
                Path { p in p.addRect(marco); p.addRect(r) }.fill(.black.opacity(0.65), style: FillStyle(eoFill: true))
                Path(r).stroke(.tint, lineWidth: 2)
                ForEach(0..<9) { i in
                    if i != 4 {
                        Circle().fill(.tint).overlay(Circle().stroke(.white, lineWidth: 2)).frame(width: 14, height: 14)
                            .position(x: r.minX + r.width * CGFloat(i % 3) / 2, y: r.minY + r.height * CGFloat(i / 3) / 2)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                if agarre == nil { agarre = agarrar(d.startLocation, r) }
                guard let agarre else { return }
                recorte = mover(agarre, dx: d.translation.width / marco.width, dy: d.translation.height / marco.height)
            }.onEnded { _ in agarre = nil })
        }
        .accessibilityElement()
        .accessibilityLabel("Imagen del sticker. Usa los botones Cuadrado y Sin recorte para cambiar el recorte")
    }

    private func agarrar(_ p: CGPoint, _ r: CGRect) -> Agarre? {
        let z: CGFloat = 28
        guard r.insetBy(dx: -z, dy: -z).contains(p) else { return nil }
        var a = Agarre(antes: recorte)
        a.izq = abs(p.x - r.minX) < z && abs(p.x - r.minX) <= abs(p.x - r.maxX)
        a.der = !a.izq && abs(p.x - r.maxX) < z
        a.arr = abs(p.y - r.minY) < z && abs(p.y - r.minY) <= abs(p.y - r.maxY)
        a.aba = !a.arr && abs(p.y - r.maxY) < z
        return a
    }

    private func mover(_ a: Agarre, dx: CGFloat, dy: CGFloat) -> CGRect {
        var x0 = a.antes.minX, x1 = a.antes.maxX, y0 = a.antes.minY, y1 = a.antes.maxY
        if !(a.izq || a.der || a.arr || a.aba) {
            let mx = max(-x0, min(1 - x1, dx)), my = max(-y0, min(1 - y1, dy))
            return a.antes.offsetBy(dx: mx, dy: my)
        }
        if a.izq { x0 = max(0, min(x1 - minimo, x0 + dx)) }
        if a.der { x1 = min(1, max(x0 + minimo, x1 + dx)) }
        if a.arr { y0 = max(0, min(y1 - minimo, y0 + dy)) }
        if a.aba { y1 = min(1, max(y0 + minimo, y1 + dy)) }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}
