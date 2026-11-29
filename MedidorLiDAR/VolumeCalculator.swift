import Foundation
import ARKit
import simd

struct VolumeResult {
    var sobre: Double          // m³ por encima del plano de referencia (relleno / acopio)
    var bajo: Double           // m³ por debajo del plano de referencia (excavación)
    var sobreEstimado: Double  // corregido por zonas sin escanear
    var bajoEstimado: Double
    var areaPlanta: Double     // m²
    var cobertura: Double      // 0…1 de la superficie dentro del perímetro con malla
    var hMax: Double           // altura máxima sobre la referencia (m)
    var hMin: Double           // profundidad máxima bajo la referencia (m, positiva)
    var celda: Float           // tamaño de celda de la malla de cálculo (m)
    var pendienteRef: Float    // pendiente del plano de referencia (%)
}

/// Calcula volúmenes a partir de la malla LiDAR (ARMeshAnchor):
/// 1. Plano de referencia ajustado a los puntos del perímetro (terreno natural).
/// 2. Se rasteriza la malla en una grilla en planta (celdas de 5 cm).
/// 3. Volumen = Σ (cota superficie − cota referencia) × área de celda.
enum VolumeCalculator {

    static func compute(perimeter: [SIMD3<Float>], meshAnchors: [ARMeshAnchor]) -> VolumeResult? {
        guard perimeter.count >= 3 else { return nil }

        let plane = Geo.fitPlane(perimeter)
        let poly = perimeter.map { SIMD2<Float>($0.x, $0.z) }

        var minX = Float.infinity, maxX = -Float.infinity
        var minZ = Float.infinity, maxZ = -Float.infinity
        for p in poly {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minZ = min(minZ, p.y); maxZ = max(maxZ, p.y)
        }
        let w = maxX - minX, d = maxZ - minZ
        guard w > 0.01, d > 0.01 else { return nil }

        var cell: Float = 0.05
        let maxCells: Float = 1_000_000
        if (w * d) / (cell * cell) > maxCells { cell = sqrt((w * d) / maxCells) }

        let nx = max(1, Int(ceil(w / cell)))
        let nz = max(1, Int(ceil(d / cell)))
        let total = nx * nz

        // Máscara de celdas dentro del perímetro
        var inside = [Bool](repeating: false, count: total)
        var insideCount = 0
        for iz in 0..<nz {
            let cz = minZ + (Float(iz) + 0.5) * cell
            for ix in 0..<nx {
                let cx = minX + (Float(ix) + 0.5) * cell
                if Geo.pointInPolygon(cx, cz, poly) {
                    inside[iz * nx + ix] = true
                    insideCount += 1
                }
            }
        }
        guard insideCount > 0 else { return nil }

        var sumY = [Float](repeating: 0, count: total)
        var cnt = [Int32](repeating: 0, count: total)

        for anchor in meshAnchors {
            let g = anchor.geometry
            let T = anchor.transform

            // Vértices a coordenadas de mundo
            let vs = g.vertices
            let vBase = vs.buffer.contents()
            var world = [SIMD3<Float>](repeating: SIMD3<Float>(repeating: 0), count: vs.count)
            for i in 0..<vs.count {
                let ptr = vBase.advanced(by: vs.offset + i * vs.stride).assumingMemoryBound(to: Float.self)
                let wp = T * SIMD4<Float>(ptr[0], ptr[1], ptr[2], 1)
                world[i] = SIMD3<Float>(wp.x, wp.y, wp.z)
            }

            let faces = g.faces
            let ipp = faces.indexCountPerPrimitive
            let bpi = faces.bytesPerIndex
            guard ipp == 3 else { continue }
            let fBase = faces.buffer.contents()

            func idx(_ f: Int, _ k: Int) -> Int {
                let off = (f * ipp + k) * bpi
                if bpi == 4 { return Int(fBase.load(fromByteOffset: off, as: UInt32.self)) }
                return Int(fBase.load(fromByteOffset: off, as: UInt16.self))
            }

            for f in 0..<faces.count {
                let ia = idx(f, 0), ib = idx(f, 1), ic = idx(f, 2)
                guard ia < world.count, ib < world.count, ic < world.count else { continue }
                let a = world[ia], b = world[ib], c = world[ic]

                // Descarta triángulos casi verticales (paredes, taludes muy parados)
                let n = simd_cross(b - a, c - a)
                let len = simd_length(n)
                guard len > 1e-9, abs(n.y / len) > 0.15 else { continue }

                let tMinX = min(a.x, b.x, c.x), tMaxX = max(a.x, b.x, c.x)
                let tMinZ = min(a.z, b.z, c.z), tMaxZ = max(a.z, b.z, c.z)
                if tMaxX < minX || tMinX > maxX || tMaxZ < minZ || tMinZ > maxZ { continue }

                let ix0 = max(0, Int(ceil((tMinX - minX) / cell - 0.5)))
                let ix1 = min(nx - 1, Int(floor((tMaxX - minX) / cell - 0.5)))
                let iz0 = max(0, Int(ceil((tMinZ - minZ) / cell - 0.5)))
                let iz1 = min(nz - 1, Int(floor((tMaxZ - minZ) / cell - 0.5)))
                if ix0 > ix1 || iz0 > iz1 { continue }

                let v0x = b.x - a.x, v0z = b.z - a.z
                let v1x = c.x - a.x, v1z = c.z - a.z
                let den = v0x * v1z - v1x * v0z
                guard abs(den) > 1e-10 else { continue }
                let e: Float = -1e-4

                for iz in iz0...iz1 {
                    let pz = minZ + (Float(iz) + 0.5) * cell - a.z
                    for ix in ix0...ix1 {
                        let k = iz * nx + ix
                        guard inside[k] else { continue }
                        let px = minX + (Float(ix) + 0.5) * cell - a.x
                        let u = (px * v1z - v1x * pz) / den
                        let v = (v0x * pz - px * v0z) / den
                        guard u >= e, v >= e, u + v <= 1 - e else { continue }
                        let y = a.y + u * (b.y - a.y) + v * (c.y - a.y)
                        sumY[k] += y
                        cnt[k] += 1
                    }
                }
            }
        }

        // Cotas por celda + relleno de huecos pequeños (2 pasadas con vecinos)
        var hasVal = [Bool](repeating: false, count: total)
        var val = [Float](repeating: 0, count: total)
        for k in 0..<total where cnt[k] > 0 {
            hasVal[k] = true
            val[k] = sumY[k] / Float(cnt[k])
        }
        for _ in 0..<2 {
            var newVal = val, newHas = hasVal
            for iz in 0..<nz {
                for ix in 0..<nx {
                    let k = iz * nx + ix
                    guard inside[k], !hasVal[k] else { continue }
                    var s: Float = 0
                    var c = 0
                    for dz in -1...1 {
                        for dx in -1...1 {
                            let jx = ix + dx, jz = iz + dz
                            if jx < 0 || jz < 0 || jx >= nx || jz >= nz { continue }
                            let j = jz * nx + jx
                            if hasVal[j] { s += val[j]; c += 1 }
                        }
                    }
                    if c >= 3 { newVal[k] = s / Float(c); newHas[k] = true }
                }
            }
            val = newVal
            hasVal = newHas
        }

        var sobre = 0.0, bajo = 0.0, hMax = 0.0, hMin = 0.0
        var covered = 0
        let cellA = Double(cell * cell)
        for iz in 0..<nz {
            let cz = minZ + (Float(iz) + 0.5) * cell
            for ix in 0..<nx {
                let k = iz * nx + ix
                guard inside[k], hasVal[k] else { continue }
                let cx = minX + (Float(ix) + 0.5) * cell
                let h = Double(val[k] - plane.y(cx, cz))
                covered += 1
                if h > 0 { sobre += h * cellA; hMax = max(hMax, h) }
                else { bajo += -h * cellA; hMin = max(hMin, -h) }
            }
        }

        let cobertura = Double(covered) / Double(insideCount)
        let faltantes = Double(insideCount - covered)
        let sobreEst = covered > 0 ? sobre + sobre / Double(covered) * faltantes : 0
        let bajoEst = covered > 0 ? bajo + bajo / Double(covered) * faltantes : 0

        return VolumeResult(
            sobre: sobre, bajo: bajo,
            sobreEstimado: sobreEst, bajoEstimado: bajoEst,
            areaPlanta: Double(Geo.polygonAreaPlan(perimeter)),
            cobertura: cobertura,
            hMax: hMax, hMin: hMin,
            celda: cell,
            pendienteRef: plane.pendientePorc
        )
    }
}
