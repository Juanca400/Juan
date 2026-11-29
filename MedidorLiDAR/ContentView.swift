import SwiftUI
import ARKit
import RealityKit

struct ContentView: View {
    @StateObject private var ar = ARMeasureController()
    @StateObject private var store = MeasurementStore()

    @State private var showHistory = false
    @State private var showSave = false
    @State private var descripcion = ""
    @State private var ancho = ""
    @State private var alto = ""
    @State private var espesor = ""
    @FocusState private var editing: Bool

    var body: some View {
        ZStack {
            ARViewContainer(controller: ar)
                .ignoresSafeArea()

            Reticula(estado: ar.targetState)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 8) {
                barraSuperior
                avisos
                Spacer()
                panelResultados
                controles
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)

            if ar.isComputing {
                ProgressView("Calculando volumen…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .onAppear {
            ar.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .sheet(isPresented: $showHistory) {
            HistoryView(store: store)
        }
        .alert("Guardar medida", isPresented: $showSave) {
            TextField("Descripción (ej. Muro eje 3)", text: $descripcion)
            Button("Guardar") { guardar() }
            Button("Cancelar", role: .cancel) { }
        } message: {
            Text(resumenGuardar)
        }
    }

    // MARK: - Barra superior

    private var barraSuperior: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Picker("Modo", selection: $ar.mode) {
                    ForEach(MeasureMode.allCases) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))

                Menu {
                    Toggle("Ver malla LiDAR", isOn: $ar.showMesh)
                    Button("Reiniciar sesión AR", systemImage: "arrow.counterclockwise") { ar.restart() }
                } label: {
                    Image(systemName: ar.showMesh ? "square.grid.3x3.fill" : "square.grid.3x3")
                        .botonRedondo()
                }

                Button { showHistory = true } label: {
                    Image(systemName: "list.bullet.rectangle").botonRedondo()
                }
            }
            HStack {
                if let d = ar.targetDistance { Text("Objetivo a \(Fmt.n(d)) m") }
                Spacer()
                Text(ar.targetState.texto)
            }
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
        }
    }

    @ViewBuilder private var avisos: some View {
        if let m = ar.trackingMessage { chip(m, icon: "exclamationmark.triangle") }
        if let a = ar.aviso { chip(a, icon: "info.circle") }
        if !ar.lidarAvailable { chip("Sin LiDAR: precisión reducida", icon: "exclamationmark.circle") }
        if let d = ar.targetDistance, d > 5 { chip("A más de 5 m baja la precisión: acércate", icon: "exclamationmark.circle") }
    }

    private func chip(_ t: String, icon: String) -> some View {
        Label(t, systemImage: icon)
            .font(.caption.bold())
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
    }

    // MARK: - Panel de resultados

    private var panelResultados: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch ar.mode {
            case .lineal: panelLineal
            case .area: panelArea
            case .volumen: panelVolumen
            }
            if editing {
                HStack { Spacer(); Button("Listo") { editing = false }.bold() }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private var panelLineal: some View {
        if ar.points.isEmpty {
            ayuda("Apunta la mira al inicio y toca +. Sigue marcando puntos para sumar tramos (ml). Con 2 puntos ves desnivel y pendiente.")
        } else {
            filaGrande("Longitud", "\(Fmt.n(ar.polylineLength)) ml")
            if let t = ar.liveSegment { fila("Tramo en curso", "\(Fmt.n(t)) m") }
            if let c = ar.componentes {
                fila("Horizontal · Vertical", "\(Fmt.n(c.h)) · \(Fmt.n(c.v)) m")
                fila("Pendiente", "\(Fmt.n(c.pend, 1)) %")
            }
        }
        HStack {
            campo("Ancho (m)", $ancho)
            campo("Alto (m)", $alto)
        }
        if let r = resultadoActual, r.unidad != "ml" {
            filaGrande(r.unidad == "m³" ? "Volumen" : "Área", "\(Fmt.n(r.cantidad, 3)) \(r.unidad)")
        }
    }

    @ViewBuilder private var panelArea: some View {
        if !ar.closed {
            ayuda(ar.points.count < 3
                  ? "Marca las esquinas de la superficie (piso, muro, placa). Mínimo 3 puntos y toca ✓."
                  : "Toca ✓ o apunta al primer punto para cerrar.")
            if ar.points.count >= 2 { fila("Perímetro parcial", "\(Fmt.n(ar.perimeter)) ml") }
        } else {
            filaGrande("Área real", "\(Fmt.n(ar.area3D)) m²")
            fila("Área en planta", "\(Fmt.n(ar.areaPlan)) m²")
            fila("Perímetro", "\(Fmt.n(ar.perimeter)) ml")
        }
        campo("Espesor / altura (m) → m³", $espesor)
        if let r = resultadoActual, r.unidad == "m³" {
            filaGrande("Volumen", "\(Fmt.n(r.cantidad, 3)) m³")
        }
    }

    @ViewBuilder private var panelVolumen: some View {
        if !ar.lidarAvailable {
            ayuda("El modo Volumen necesita un iPhone con LiDAR (modelos Pro / Pro Max).")
        } else if !ar.closed {
            ayuda("1) Marca el borde del acopio o excavación al nivel del terreno natural.  2) Cierra con ✓.  3) Recorre la zona hasta cubrirla con la malla y toca ↻ para recalcular.")
            if ar.points.count >= 2 { fila("Perímetro parcial", "\(Fmt.n(ar.perimeter)) ml") }
        } else if let v = ar.volumeResult {
            filaGrande(v.bajoEstimado >= v.sobreEstimado ? "Excavación" : "Relleno / acopio",
                       "\(Fmt.n(max(v.bajoEstimado, v.sobreEstimado))) m³")
            fila("Sobre la referencia", "\(Fmt.n(v.sobreEstimado)) m³")
            fila("Bajo la referencia", "\(Fmt.n(v.bajoEstimado)) m³")
            fila("Altura máx. · Prof. máx.", "\(Fmt.n(v.hMax)) · \(Fmt.n(v.hMin)) m")
            fila("Área en planta", "\(Fmt.n(v.areaPlanta)) m²")
            fila("Superficie escaneada", "\(Fmt.n(v.cobertura * 100, 0)) %")
                .foregroundStyle(v.cobertura < 0.9 ? Color.orange : Color.primary)
            if v.cobertura < 0.9 {
                ayuda("Escanea las zonas que faltan y toca ↻; lo no escaneado se está estimando.")
            }
        } else {
            ayuda("Toca ↻ para calcular el volumen.")
        }
    }

    private func fila(_ t: String, _ v: String) -> some View {
        HStack {
            Text(t).foregroundStyle(.secondary)
            Spacer()
            Text(v).monospacedDigit()
        }
        .font(.subheadline)
    }

    private func filaGrande(_ t: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(t).font(.headline)
            Spacer()
            Text(v).font(.title2.bold()).monospacedDigit()
        }
    }

    private func ayuda(_ t: String) -> some View {
        Text(t)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func campo(_ titulo: String, _ texto: Binding<String>) -> some View {
        TextField(titulo, text: texto)
            .keyboardType(.decimalPad)
            .focused($editing)
            .padding(8)
            .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Controles

    private var controles: some View {
        HStack(spacing: 16) {
            Button { ar.undo() } label: {
                Image(systemName: "arrow.uturn.backward").botonRedondo()
            }
            .disabled(ar.points.isEmpty)

            Button { ar.clearPoints() } label: {
                Image(systemName: "trash").botonRedondo()
            }
            .disabled(ar.points.isEmpty)

            Button { ar.addPoint() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 76, height: 76)
                    .background(Circle().fill(Color.white))
            }
            .disabled(ar.closed)
            .opacity(ar.closed ? 0.4 : 1)

            if ar.mode == .volumen && ar.closed {
                Button { ar.computeVolume() } label: {
                    Image(systemName: "arrow.clockwise").botonRedondo()
                }
            } else {
                Button { ar.closePolygon() } label: {
                    Image(systemName: "checkmark").botonRedondo()
                }
                .disabled(ar.mode == .lineal || ar.points.count < 3 || ar.closed)
                .opacity(ar.mode == .lineal ? 0 : 1)
            }

            Button {
                descripcion = ""
                showSave = true
            } label: {
                Image(systemName: "square.and.arrow.down").botonRedondo()
            }
            .disabled(resultadoActual == nil)
        }
    }

    // MARK: - Resultado actual y guardado

    private var resultadoActual: Resultado? {
        switch ar.mode {
        case .lineal:
            guard ar.points.count >= 2 else { return nil }
            let L = Double(ar.polylineLength)
            let a = Fmt.parse(ancho) ?? 0
            let h = Fmt.parse(alto) ?? 0
            if a > 0 && h > 0 {
                return Resultado(cantidad: L * a * h, unidad: "m³",
                                 detalle: "L = \(Fmt.n(L)) ml × \(Fmt.n(a)) × \(Fmt.n(h)) m")
            }
            if a > 0 {
                return Resultado(cantidad: L * a, unidad: "m²",
                                 detalle: "L = \(Fmt.n(L)) ml × ancho \(Fmt.n(a)) m")
            }
            var det = "\(ar.points.count) puntos"
            if let c = ar.componentes {
                det += " | H \(Fmt.n(c.h)) m, V \(Fmt.n(c.v)) m, pend. \(Fmt.n(c.pend, 1)) %"
            }
            return Resultado(cantidad: L, unidad: "ml", detalle: det)

        case .area:
            guard ar.closed else { return nil }
            let A = Double(ar.area3D)
            let base = "Planta \(Fmt.n(ar.areaPlan)) m² | Perímetro \(Fmt.n(ar.perimeter)) ml"
            if let e = Fmt.parse(espesor), e > 0 {
                return Resultado(cantidad: A * e, unidad: "m³",
                                 detalle: "A = \(Fmt.n(A)) m² × e = \(Fmt.n(e, 3)) m | \(base)")
            }
            return Resultado(cantidad: A, unidad: "m²", detalle: base)

        case .volumen:
            guard ar.closed, let v = ar.volumeResult else { return nil }
            let esExcavacion = v.bajoEstimado >= v.sobreEstimado
            return Resultado(
                cantidad: max(v.bajoEstimado, v.sobreEstimado),
                unidad: "m³",
                detalle: "\(esExcavacion ? "Excavación" : "Relleno/acopio") | Sobre \(Fmt.n(v.sobreEstimado)) m³, bajo \(Fmt.n(v.bajoEstimado)) m³ | Área planta \(Fmt.n(v.areaPlanta)) m² | Escaneado \(Fmt.n(v.cobertura * 100, 0)) %"
            )
        }
    }

    private var resumenGuardar: String {
        guard let r = resultadoActual else { return "" }
        return "\(Fmt.n(r.cantidad, 3)) \(r.unidad)\n\(r.detalle)"
    }

    private func guardar() {
        guard let r = resultadoActual else { return }
        let d = descripcion.trimmingCharacters(in: .whitespaces)
        store.add(SavedMeasurement(
            descripcion: d.isEmpty ? "Medida \(store.items.count + 1)" : d,
            tipo: ar.mode.rawValue,
            cantidad: r.cantidad,
            unidad: r.unidad,
            detalle: r.detalle
        ))
        ar.notify("Guardado: \(Fmt.n(r.cantidad, 3)) \(r.unidad)")
    }
}

// MARK: - Mira central

struct Reticula: View {
    let estado: TargetState

    private var color: Color {
        switch estado {
        case .mesh: return .green
        case .plane: return .yellow
        case .none: return .red
        }
    }

    var body: some View {
        ZStack {
            Circle().stroke(color, lineWidth: 2).frame(width: 34, height: 34)
            Rectangle().fill(color).frame(width: 2, height: 14)
            Rectangle().fill(color).frame(width: 14, height: 2)
        }
        .shadow(color: .black.opacity(0.6), radius: 2)
    }
}

// MARK: - Vista AR

struct ARViewContainer: UIViewRepresentable {
    let controller: ARMeasureController

    func makeUIView(context: Context) -> ARView {
        let v = controller.arView
        let coaching = ARCoachingOverlayView()
        coaching.session = v.session
        coaching.goal = .tracking
        coaching.activatesAutomatically = true
        coaching.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        coaching.frame = v.bounds
        v.addSubview(coaching)
        return v
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}

extension View {
    func botonRedondo() -> some View {
        self
            .font(.title3)
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .background(.ultraThinMaterial, in: Circle())
    }
}
