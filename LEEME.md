# Medidor LiDAR — cantidades de obra (ml, m², m³)

App para iPhone (SwiftUI + ARKit + RealityKit) que usa el sensor LiDAR para medir en obra.

## Qué hace

| Modo | Cómo se usa | Resultado |
|---|---|---|
| **Lineal** | Marca puntos con la mira y el botón **+** | Longitud en **ml** (suma de tramos). Con 2 puntos: distancia horizontal, desnivel y pendiente %. Si escribes **ancho** → m²; con **ancho × alto** → m³ (zanjas, vigas, sardineles) |
| **Área** | Marca las esquinas y cierra con **✓** (o apuntando al primer punto) | **Área real** (sirve para muros, enlucidos, cubiertas inclinadas), **área en planta** y **perímetro**. Con **espesor** → m³ (placas, contrapisos, pisos) |
| **Volumen** | Marca el borde del acopio o la excavación al nivel del terreno natural, cierra y recorre la zona escaneando | **m³ de excavación** y **m³ de relleno/acopio** a partir de la malla 3D del LiDAR, más altura máxima, profundidad máxima, área en planta y % escaneado |

- **Mira de colores:** verde = está midiendo sobre la malla LiDAR (lo más preciso), amarillo = plano estimado, rojo = sin superficie.
- **Historial:** guarda cada medida con su descripción (ej. "Muro eje 3") y la exporta en **CSV para Excel** (separador `;`, coma decimal).
- El botón de malla (arriba) muestra lo que el LiDAR ya escaneó.

## Cómo funciona el volumen

1. Con los puntos del perímetro se ajusta un **plano de referencia** (el terreno natural, aunque esté inclinado).
2. La malla del LiDAR se pasa a una grilla de celdas de 5 cm en planta.
3. Volumen = Σ (cota de la superficie − cota de referencia) × área de celda. Lo que queda por encima es relleno/acopio; lo de abajo, excavación.
4. Si no escaneaste algo, la app lo estima con el promedio y te avisa con el % escaneado. Escanea más y toca **↻**.

## Cómo instalarla en tu iPhone

Necesitas un **Mac con Xcode 15 o superior** (gratis en el App Store) y un iPhone con LiDAR (12 Pro / 13 Pro / 14 Pro / 15 Pro / 16 Pro / 17 Pro o sus Max).

1. Abre `MedidorLiDAR.xcodeproj` con Xcode.
2. Haz clic en el proyecto → target **MedidorLiDAR** → **Signing & Capabilities** → en **Team** elige tu Apple ID (se puede agregar gratis en Xcode → Settings → Accounts).
3. Si sale un error con el Bundle Identifier, cámbialo por uno único, ej. `com.tunombre.medidorlidar`.
4. Conecta el iPhone por cable, selecciónalo arriba como destino y presiona **▶ Run**.
5. En el iPhone: Ajustes → General → VPN y gestión de dispositivos → confía en tu certificado. Activa también el **Modo desarrollador** si lo pide (Ajustes → Privacidad y seguridad).

Con Apple ID gratis la app dura 7 días instalada (se reinstala con Run). Con la cuenta de desarrollador (USD 99/año) dura 1 año y la puedes pasar por TestFlight.

## Precisión (importante)

- El LiDAR trabaja bien **hasta ~5 m**; a más distancia, la app avisa. Lo normal es un error de **1–2 cm** por punto a corta distancia.
- Para volúmenes, el error depende de qué tan completo esté el escaneo y de cuán bien marques el terreno natural. Sirve para **control y estimación de cantidades en obra**, no reemplaza un levantamiento topográfico para cortes de obra o actas.
- Muévete despacio, con buena luz, y evita superficies con agua, vidrio o muy oscuras.

## Archivos

- `ARMeasureController.swift` — sesión AR, LiDAR, puntos, líneas y etiquetas 3D
- `VolumeCalculator.swift` — cálculo de volumen desde la malla
- `Geometry.swift` — longitudes, áreas (Newell), plano de referencia
- `ContentView.swift` — interfaz
- `HistoryView.swift` / `Models.swift` — historial y exportación CSV
