# Juan — Medidor LiDAR

App para iPhone con LiDAR (SwiftUI + ARKit) que mide longitudes (ml), áreas (m²) y volúmenes (m³) en obra.
La descripción completa de la app está en [`LEEME.md`](LEEME.md).

## Instalarla en el iPhone sin Mac (gratis)

Requisitos: iPhone con LiDAR (12 Pro a 17 Pro o sus Max), una computadora con Windows o Mac y un Apple ID.

1. **Descarga el .ipa:** en GitHub ve a **Actions** → **Compilar IPA (sin firmar)** → elige la última ejecución en verde → al final, en *Artifacts*, descarga `MedidorLiDAR-ipa` y descomprímelo. Para compilar de nuevo a mano, usa **Run workflow** en esa misma página.
2. **Instala Sideloadly** (sideloadly.io) en la computadora. En Windows instala también iTunes e iCloud de la web de Apple (no los de la Microsoft Store).
3. Conecta el iPhone por cable y acepta "Confiar en esta computadora".
4. En Sideloadly arrastra el `.ipa`, escribe tu Apple ID y presiona **Start**. Sideloadly firma la app con tu cuenta.
5. En el iPhone:
   - Ajustes → General → VPN y gestión de dispositivos → confía en tu Apple ID.
   - Ajustes → Privacidad y seguridad → **Modo desarrollador** → activar (el iPhone se reinicia).

Con un Apple ID gratis la app **caduca a los 7 días**. Para renovarla, repite el paso 4; el historial de medidas se conserva.
Para evitar reinstalarla cada semana hace falta la cuenta de desarrollador de Apple (USD 99 al año) y TestFlight.

## Desarrollo en la nube (Claude Code)

El entorno de la nube es Linux, así que ahí no se puede compilar para iOS. Lo que sí se puede hacer:

```bash
swiftc -parse MedidorLiDAR/*.swift   # revisión de sintaxis
```

La compilación real la hace el workflow de GitHub Actions en una máquina macOS.
