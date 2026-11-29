import ARKit
import RealityKit
import Combine
import UIKit

enum TargetState {
    case none, plane, mesh
    var texto: String {
        switch self {
        case .mesh: return "LiDAR ✓"
        case .plane: return "Plano estimado"
        case .none: return "Sin superficie"
        }
    }
}

@MainActor
final class ARMeasureController: NSObject, ObservableObject, ARSessionDelegate {

    let arView: ARView
    let lidarAvailable: Bool

    @Published var mode: MeasureMode = .lineal {
        didSet {
            guard oldValue != mode else { return }
            clearPoints()
            if mode == .volumen && lidarAvailable { showMesh = true }
        }
    }
    @Published private(set) var points: [SIMD3<Float>] = []
    @Published private(set) var closed = false
    @Published private(set) var targetState: TargetState = .none
    @Published private(set) var targetDistance: Float?
    @Published private(set) var liveSegment: Float?
    @Published private(set) var trackingMessage: String?
    @Published private(set) var isComputing = false
    @Published private(set) var volumeResult: VolumeResult?
    @Published var aviso: String?
    @Published var showMesh = false { didSet { applyDebug() } }

    private let root: AnchorEntity
    private let reticle: ModelEntity
    private let previewLine: ModelEntity
    private let lineMesh: MeshResource
    private let pointMesh: MeshResource
    private var groups: [[Entity]] = []
    private var closingGroup: [Entity] = []
    private var labels: [Entity] = []
    private var updateSub: Cancellable?
    private var currentTarget: SIMD3<Float>?
    private var lastPublish: CFTimeInterval = 0
    private var avisoTask: Task<Void, Never>?
    private var started = false

    override init() {
        lidarAvailable = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        root = AnchorEntity(world: SIMD3<Float>(0, 0, 0))
        lineMesh = MeshResource.generateBox(size: SIMD3<Float>(0.004, 0.004, 1))
        pointMesh = MeshResource.generateSphere(radius: 0.008)
        reticle = ModelEntity(mesh: .generateSphere(radius: 0.006),
                              materials: [UnlitMaterial(color: .systemGreen)])
        previewLine = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.003, 0.003, 1)),
                                  materials: [UnlitMaterial(color: .systemYellow)])
        super.init()

        arView.scene.addAnchor(root)
        root.addChild(reticle)
        root.addChild(previewLine)
        reticle.isEnabled = false
        previewLine.isEnabled = false

        if lidarAvailable {
            // La malla LiDAR recibe colisiones para poder "disparar" rayos contra ella
            arView.environment.sceneUnderstanding.options.insert(.collision)
        }

        updateSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            MainActor.assumeIsolated { self?.onUpdate() }
        }
    }

    // MARK: - Sesión AR

    func start() {
        guard !started else { return }
        started = true
        runSession(reset: false)
    }

    func restart() {
        clearPoints()
        runSession(reset: true)
        notify("Sesión AR reiniciada")
    }

    private func runSession(reset: Bool) {
        guard ARWorldTrackingConfiguration.isSupported else {
            trackingMessage = "Este dispositivo no soporta AR"
            return
        }
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        if lidarAvailable { config.sceneReconstruction = .mesh }
        arView.session.delegate = self
        if reset {
            arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        } else {
            arView.session.run(config)
        }
    }

    private func applyDebug() {
        arView.debugOptions = showMesh ? [.showSceneUnderstanding] : []
    }

    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let msg: String?
        switch camera.trackingState {
        case .normal:
            msg = nil
        case .notAvailable:
            msg = "Seguimiento no disponible"
        case .limited(let r):
            switch r {
            case .initializing: msg = "Iniciando… mueve el iPhone despacio"
            case .excessiveMotion: msg = "Muévete más despacio"
            case .insufficientFeatures: msg = "Poca luz o superficie sin textura"
            case .relocalizing: msg = "Relocalizando…"
            @unknown default: msg = "Seguimiento limitado"
            }
        }
        Task { @MainActor [weak self] in self?.trackingMessage = msg }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let m = error.localizedDescription
        Task { @MainActor [weak self] in self?.trackingMessage = "Error AR: \(m)" }
    }

    // MARK: - Bucle por fotograma

    private func onUpdate() {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        let hit = raycast(center)
        currentTarget = hit?.position

        if let p = hit?.position {
            reticle.isEnabled = true
            reticle.position = p
        } else {
            reticle.isEnabled = false
        }

        if !closed, let last = points.last, let p = currentTarget {
            place(previewLine, from: last, to: p)
        } else {
            previewLine.isEnabled = false
        }

        let cam = arView.cameraTransform.translation
        for l in labels { orientLabel(l, cam: cam) }

        // Publicar a la interfaz ~10 veces por segundo
        let now = CACurrentMediaTime()
        guard now - lastPublish > 0.1 else { return }
        lastPublish = now

        let newState: TargetState
        if let h = hit { newState = h.fromMesh ? .mesh : .plane } else { newState = .none }
        if newState != targetState { targetState = newState }
        targetDistance = currentTarget.map { simd_distance($0, cam) }
        if !closed, let last = points.last, let p = currentTarget {
            liveSegment = simd_distance(last, p)
        } else if liveSegment != nil {
            liveSegment = nil
        }
    }

    /// Primero intenta la malla LiDAR (más precisa); si no, un plano estimado.
    private func raycast(_ pt: CGPoint) -> (position: SIMD3<Float>, fromMesh: Bool)? {
        if lidarAvailable,
           let hit = arView.hitTest(pt, query: .nearest, mask: .sceneUnderstanding).first {
            return (hit.position, true)
        }
        if let r = arView.raycast(from: pt, allowing: .estimatedPlane, alignment: .any).first {
            let c = r.worldTransform.columns.3
            return (SIMD3<Float>(c.x, c.y, c.z), false)
        }
        return nil
    }

    // MARK: - Puntos

    func addPoint() {
        guard !closed else { return }
        guard let t = currentTarget else {
            notify("Apunta la mira a una superficie", error: true)
            return
        }
        // Cerrar automáticamente si se apunta al primer punto
        if mode != .lineal, points.count >= 3, simd_distance(t, points[0]) < 0.04 {
            closePolygon()
            return
        }
        var group: [Entity] = []
        let marker = ModelEntity(mesh: pointMesh, materials: [UnlitMaterial(color: .systemYellow)])
        marker.position = t
        root.addChild(marker)
        group.append(marker)
        if let last = points.last { group += addSegment(from: last, to: t) }
        points.append(t)
        groups.append(group)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func closePolygon() {
        guard mode != .lineal, !closed, points.count >= 3 else { return }
        closed = true
        closingGroup = addSegment(from: points[points.count - 1], to: points[0])
        let texto = mode == .area ? "\(Fmt.n(Geo.polygonArea3D(points))) m²" : "Perímetro cerrado"
        let lbl = makeLabel(texto, big: true)
        lbl.position = Geo.centroid(points) + SIMD3<Float>(0, 0.05, 0)
        root.addChild(lbl)
        labels.append(lbl)
        closingGroup.append(lbl)
        previewLine.isEnabled = false
        liveSegment = nil
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if mode == .volumen { computeVolume() }
    }

    func undo() {
        if closed {
            remove(closingGroup)
            closingGroup = []
            closed = false
            volumeResult = nil
            return
        }
        guard !points.isEmpty, !groups.isEmpty else { return }
        points.removeLast()
        remove(groups.removeLast())
    }

    func clearPoints() {
        for g in groups { remove(g) }
        groups = []
        remove(closingGroup)
        closingGroup = []
        points = []
        closed = false
        volumeResult = nil
        liveSegment = nil
        previewLine.isEnabled = false
    }

    // MARK: - Volumen

    func computeVolume() {
        guard mode == .volumen, closed, points.count >= 3, !isComputing else { return }
        let anchors = arView.session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        guard !anchors.isEmpty else {
            notify("Aún no hay malla. Recorre la zona apuntando al terreno.", error: true)
            return
        }
        isComputing = true
        let perim = points
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000) // deja ver el indicador
            let r = VolumeCalculator.compute(perimeter: perim, meshAnchors: anchors)
            guard let self else { return }
            self.volumeResult = r
            self.isComputing = false
            if r == nil { self.notify("No se pudo calcular: revisa el perímetro", error: true) }
        }
    }

    // MARK: - Resultados

    var polylineLength: Float { Geo.polylineLength(points) }
    var perimeter: Float { closed ? Geo.perimeter(points) : Geo.polylineLength(points) }
    var area3D: Float { closed ? Geo.polygonArea3D(points) : 0 }
    var areaPlan: Float { closed ? Geo.polygonAreaPlan(points) : 0 }

    /// Para 2 puntos: distancia horizontal, desnivel y pendiente
    var componentes: (h: Float, v: Float, pend: Float)? {
        guard points.count == 2 else { return nil }
        let d = points[1] - points[0]
        let h = simd_length(SIMD2<Float>(d.x, d.z))
        let v = abs(d.y)
        return (h, v, h > 0.001 ? v / h * 100 : 0)
    }

    func notify(_ text: String, error: Bool = false) {
        aviso = text
        if error { UINotificationFeedbackGenerator().notificationOccurred(.error) }
        avisoTask?.cancel()
        avisoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.aviso = nil
        }
    }

    // MARK: - Entidades 3D

    private func addSegment(from a: SIMD3<Float>, to b: SIMD3<Float>) -> [Entity] {
        let line = ModelEntity(mesh: lineMesh, materials: [UnlitMaterial(color: .white)])
        root.addChild(line)
        place(line, from: a, to: b)
        let label = makeLabel("\(Fmt.n(simd_distance(a, b))) m")
        label.position = (a + b) / 2 + SIMD3<Float>(0, 0.03, 0)
        root.addChild(label)
        labels.append(label)
        return [line, label]
    }

    private func place(_ line: Entity, from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let d = b - a
        let len = simd_length(d)
        guard len > 1e-4 else { line.isEnabled = false; return }
        var dir = d / len
        if dir.z < 0 { dir = -dir } // la caja es simétrica; evita giros de 180°
        line.isEnabled = true
        line.position = (a + b) / 2
        line.orientation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: dir)
        line.scale = SIMD3<Float>(1, 1, len)
    }

    private func makeLabel(_ text: String, big: Bool = false) -> Entity {
        let size: CGFloat = big ? 0.045 : 0.03
        let mesh = MeshResource.generateText(text,
                                             extrusionDepth: 0.001,
                                             font: .systemFont(ofSize: size, weight: .bold))
        let textEnt = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .white)])
        let b = mesh.bounds
        textEnt.position = SIMD3<Float>(-b.center.x, -b.center.y, 0.001)
        let bg = ModelEntity(mesh: .generatePlane(width: b.extents.x + 0.02,
                                                  height: b.extents.y + 0.012,
                                                  cornerRadius: 0.005),
                             materials: [UnlitMaterial(color: UIColor(white: 0.12, alpha: 1))])
        let parent = Entity()
        parent.addChild(bg)
        parent.addChild(textEnt)
        return parent
    }

    /// Las etiquetas siempre miran a la cámara y crecen con la distancia
    private func orientLabel(_ l: Entity, cam: SIMD3<Float>) {
        let p = l.position(relativeTo: nil)
        let dx = cam.x - p.x, dz = cam.z - p.z
        l.orientation = simd_quatf(angle: atan2(dx, dz), axis: SIMD3<Float>(0, 1, 0))
        let s = min(max(simd_distance(cam, p) / 1.2, 0.5), 4)
        l.scale = SIMD3<Float>(repeating: s)
    }

    private func remove(_ es: [Entity]) {
        for e in es {
            e.removeFromParent()
            labels.removeAll { $0 === e }
        }
    }
}
