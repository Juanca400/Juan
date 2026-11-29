import Foundation
import simd

/// Plano de referencia y = ym + a·(x − xm) + b·(z − zm)  (Y es la vertical en ARKit)
struct RefPlane {
    var xm: Float
    var zm: Float
    var ym: Float
    var a: Float
    var b: Float

    func y(_ x: Float, _ z: Float) -> Float { ym + a * (x - xm) + b * (z - zm) }
    var pendientePorc: Float { sqrt(a * a + b * b) * 100 }
}

enum Geo {
    static func centroid(_ p: [SIMD3<Float>]) -> SIMD3<Float> {
        guard !p.isEmpty else { return SIMD3<Float>(repeating: 0) }
        return p.reduce(SIMD3<Float>(repeating: 0), +) / Float(p.count)
    }

    /// Longitud de la poligonal abierta (ml)
    static func polylineLength(_ p: [SIMD3<Float>]) -> Float {
        guard p.count >= 2 else { return 0 }
        var s: Float = 0
        for i in 1..<p.count { s += simd_distance(p[i - 1], p[i]) }
        return s
    }

    /// Perímetro de la poligonal cerrada (ml)
    static func perimeter(_ p: [SIMD3<Float>]) -> Float {
        guard p.count >= 3 else { return polylineLength(p) }
        return polylineLength(p) + simd_distance(p[p.count - 1], p[0])
    }

    /// Área real del polígono en su propio plano (método de Newell). Sirve para pisos, muros y superficies inclinadas.
    static func polygonArea3D(_ p: [SIMD3<Float>]) -> Float {
        guard p.count >= 3 else { return 0 }
        let c = centroid(p)
        var n = SIMD3<Float>(repeating: 0)
        for i in 0..<p.count {
            let a = p[i] - c
            let b = p[(i + 1) % p.count] - c
            n += simd_cross(a, b)
        }
        return simd_length(n) * 0.5
    }

    /// Área proyectada en planta (horizontal)
    static func polygonAreaPlan(_ p: [SIMD3<Float>]) -> Float {
        guard p.count >= 3 else { return 0 }
        let c = centroid(p)
        var s: Float = 0
        for i in 0..<p.count {
            let a = p[i] - c
            let b = p[(i + 1) % p.count] - c
            s += a.x * b.z - b.x * a.z
        }
        return abs(s) * 0.5
    }

    /// Punto dentro de polígono en planta (x, z)
    static func pointInPolygon(_ x: Float, _ z: Float, _ poly: [SIMD2<Float>]) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let pi = poly[i], pj = poly[j]
            if (pi.y > z) != (pj.y > z) {
                let xCross = (pj.x - pi.x) * (z - pi.y) / (pj.y - pi.y) + pi.x
                if x < xCross { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Ajuste por mínimos cuadrados de un plano y = f(x, z) a los puntos del perímetro.
    static func fitPlane(_ p: [SIMD3<Float>]) -> RefPlane {
        let c = centroid(p)
        var sxx: Float = 0, sxz: Float = 0, szz: Float = 0, sxy: Float = 0, szy: Float = 0
        for q in p {
            let dx = q.x - c.x, dz = q.z - c.z, dy = q.y - c.y
            sxx += dx * dx; sxz += dx * dz; szz += dz * dz
            sxy += dx * dy; szy += dz * dy
        }
        let det = sxx * szz - sxz * sxz
        var a: Float = 0, b: Float = 0
        if abs(det) > 1e-6 * max(sxx * szz, 1e-9) {
            a = (sxy * szz - sxz * szy) / det
            b = (sxx * szy - sxz * sxy) / det
        }
        return RefPlane(xm: c.x, zm: c.z, ym: c.y, a: a, b: b)
    }
}
