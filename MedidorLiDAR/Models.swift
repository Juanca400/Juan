import SwiftUI

enum MeasureMode: String, CaseIterable, Identifiable {
    case lineal = "Lineal"
    case area = "Área"
    case volumen = "Volumen"
    var id: String { rawValue }
}

struct Resultado {
    var cantidad: Double
    var unidad: String
    var detalle: String
}

struct SavedMeasurement: Identifiable, Codable {
    var id = UUID()
    var fecha = Date()
    var descripcion: String
    var tipo: String
    var cantidad: Double
    var unidad: String
    var detalle: String
}

struct TotalUnidad: Identifiable {
    var unidad: String
    var total: Double
    var id: String { unidad }
}

enum Fmt {
    private static let nf: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "es_CO")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        return f
    }()

    static func n(_ v: Double, _ d: Int = 2) -> String {
        nf.minimumFractionDigits = d
        nf.maximumFractionDigits = d
        return nf.string(from: NSNumber(value: v)) ?? String(v)
    }

    static func n(_ v: Float, _ d: Int = 2) -> String { n(Double(v), d) }

    /// Acepta "0,15" o "0.15"
    static func parse(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }
}

@MainActor
final class MeasurementStore: ObservableObject {
    @Published private(set) var items: [SavedMeasurement] = []
    private let key = "medidas_lidar_v1"

    init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let v = try? JSONDecoder().decode([SavedMeasurement].self, from: d) {
            items = v
        }
    }

    func add(_ m: SavedMeasurement) { items.insert(m, at: 0); persist() }
    func delete(at offsets: IndexSet) { items.remove(atOffsets: offsets); persist() }
    func deleteAll() { items.removeAll(); persist() }

    private func persist() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: key) }
    }

    var totales: [TotalUnidad] {
        ["ml", "m²", "m³"].compactMap { u in
            let sel = items.filter { $0.unidad == u }
            guard !sel.isEmpty else { return nil }
            return TotalUnidad(unidad: u, total: sel.reduce(0) { $0 + $1.cantidad })
        }
    }

    /// CSV con ";" y coma decimal, listo para Excel en español.
    func exportCSV() -> URL? {
        let df = DateFormatter()
        df.locale = Locale(identifier: "es_CO")
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var s = "\u{FEFF}Fecha;Descripción;Tipo;Cantidad;Unidad;Detalle\n"
        for m in items.reversed() {
            let campos = [df.string(from: m.fecha), m.descripcion, m.tipo, Fmt.n(m.cantidad, 3), m.unidad, m.detalle]
            s += campos.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ";") + "\n"
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Cantidades_LiDAR.csv")
        do {
            try s.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
