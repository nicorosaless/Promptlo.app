# Deploy de Promptlo.app

Este documento resume el estado actual, lo que queda por hacer a nivel de app, y el proceso para preparar y publicar un release firmado y notarizado.

La guía es práctica y accionable. Se apoya en los scripts existentes del repo y enlaza pasos de verificación. Úsalo como checklist en cada release.

## Estado actual (resumen)

- Build estable vía `./Scripts/build_app.sh Release` (sin sudo).
- Backend Python se empaqueta como código fuente en `Resources/backend_py` (sin venv dentro del bundle).
- Script de firma y notarización: `./Scripts/sign_and_notarize.sh`.
- Documentación de empaquetado en `PACKAGING.md` y uso en `README.md`.

## Pendientes a nivel de app (antes de un 1.0)

- Deprecations SwiftUI: migrar `onChange` al API moderno donde aplique, cuidando tipos.
- Entitlements: confirmar que Hardened Runtime es suficiente. No activar App Sandbox a menos que se planifique el soporte del backend (subproceso Python y networking).
- QA funcional en máquina limpia: permisos de Accesibilidad, hotkeys, overlay HUD, captura de texto, conectividad a backend.
- Manejo de errores y UX primera ejecución: mensajes claros si falta Python/venv o si falla el backend; guiar al usuario.
- Telemetría/Logs (opcional): nivel de logging y ruta en disco; redactar política de datos si aplica.
- Licencias de terceros: generar listado (Swift + Python `requirements.txt`) y añadir a repo y/o About.
- Rendimiento: prueba de frío y caliente del backend; tiempos de respuesta aceptables bajo carga típica.
- Seguridad: verificar que no se exponen APIs locales fuera de localhost; puerto correcto (8080) y sólo loopback.

## Pendientes para deploy (pipeline de release)

1) Requisitos previos
- Cuenta Apple Developer (Individual/Company) activa.
- Certificado “Developer ID Application” instalado en tu llavero de login (no en System) y con confianza válida.
- Acceso a notarización configurado con `notarytool` (keychain profile) y Team ID.
- Xcode instalado (>= 15.x/26.x SDK) y CLT.

2) Versionado
- Actualiza versión y build en el proyecto (Info.plist del app target):
  - CFBundleShortVersionString (ej. 0.7.0)
  - CFBundleVersion (incremental, ej. 70)
- Añade/actualiza CHANGELOG.md con mejoras y fixes.

3) Build de release
- Ejecuta sin sudo:
  - `./Scripts/build_app.sh Release`
- Artefactos esperados:
  - `build/Promptlo.app`
  - `build/Promptlo.app.zip` (para distribución directa)

4) Firma y notarización
- Configura credenciales (una sola vez):
  - `xcrun notarytool store-credentials <ALIAS>` con Apple ID, Team ID y app-specific password.
- Exporta variables (puedes usar un `.env.local` y hacer `source`):
  - `SIGN_IDENTITY` = Nombre exacto del cert Developer ID Application, p.ej. `Developer ID Application: Tu Nombre (TEAMID1234)`
  - `TEAM_ID` = `TEAMID1234`
  - `NOTARY_PROFILE` = alias configurado en notarytool, p.ej. `PROMPTLO_NOTARY`
- Ejecuta:
  - `./Scripts/sign_and_notarize.sh build/Promptlo.app`
- Resultado esperado:
  - Firma ok, envío a notarytool, retorno “Accepted”, y stapling aplicado.

5) Verificación de seguridad (post-notarización)
- Validación local:
  - `spctl --assess --type execute -vv build/Promptlo.app`
  - `codesign --verify --deep --strict --verbose=2 build/Promptlo.app`
  - `xcrun stapler validate build/Promptlo.app`
- Prueba en máquina limpia (o VM): abrir vía Finder, sin diálogos de bloqueo por Gatekeeper.

6) QA final en máquina limpia
- Primera ejecución: permisos de Accesibilidad y automatización.
- Atajos de teclado: registro, colisiones y funcionamiento.
- Overlay HUD: render correcto en múltiples monitores/Escala.
- Backend: que levante y responda en `http://127.0.0.1:8080/healthz`.
- Flujo principal de optimización: entrada → petición → resultado.

7) Publicación
- Crear tag y GitHub Release:
  - Título: `vX.Y.Z`
  - Adjuntar `Promptlo.app.zip` y checksums (SHA256).
  - Notas de release desde CHANGELOG.
- Opcional: canal beta y canal estable.

## Comandos útiles

> Nota: Ejecútalos desde la raíz del repo y sin sudo.

- Preparar backend en entorno de desarrollo (no se empaqueta venv):

```bash
./Scripts/prepare_backend.sh
```

- Build de Release:

```bash
./Scripts/build_app.sh Release
```

- Firma + notarización:

```bash
export SIGN_IDENTITY="Developer ID Application: Tu Nombre (TEAMID1234)"
export TEAM_ID="TEAMID1234"
export NOTARY_PROFILE="PROMPTLO_NOTARY"
./Scripts/sign_and_notarize.sh build/Promptlo.app
```

- Verificación post-notarización:

```bash
spctl --assess --type execute -vv build/Promptlo.app
codesign --verify --deep --strict --verbose=2 build/Promptlo.app
xcrun stapler validate build/Promptlo.app
```

- Salud del backend dentro del app en ejecución (espera puerto 8080):

```bash
curl -fsS http://127.0.0.1:8080/healthz
```

## Troubleshooting rápido

- Error al firmar/notarizar (exit 1):
  - Verifica que `SIGN_IDENTITY` coincide exactamente con el certificado instalado y que está en llavero de login.
  - Asegura que `NOTARY_PROFILE` existe: `xcrun notarytool list-profiles`.
  - Comprueba que el llavero está desbloqueado y que `codesign` puede acceder a la clave privada.
  - Si el zip no está firmado correctamente, el notary puede rechazar; vuelve a firmar el `.app` y reintenta.

- Sandbox denials durante el build (rsync “Operation not permitted”):
  - En este proyecto ya se deshabilitó el “User Script Sandboxing” y se declararon input paths del script de copia.
  - Evita ejecutar el build con sudo; cambia permisos en el workspace si fuese necesario.

- Venvs en el bundle:
  - No incluyas `.venv/` o `venv/` dentro de `Resources/backend_py`.
  - El script de build limpia rastros comunes y `rsync` ya excluye esas rutas.

- Python.h no encontrado / compilación C-ext al build:
  - Es síntoma de venv embebido. Asegúrate de que sólo se empaqueta código fuente del backend.

## Checklist express de release ✅

- [ ] Versionar (ShortVersion/Build) y actualizar CHANGELOG
- [ ] Build Release (sin sudo) y validar contenidos del bundle
- [ ] Firmar + Notarizar y “Accepted” por Apple
- [ ] Verificación: spctl/codesign/stapler → OK
- [ ] QA en máquina limpia: permisos, hotkeys, overlay, backend 8080 → OK
- [ ] Publicar Release en GitHub con binarios y checksums
- [ ] Registrar incidencias/retroalimentación para el siguiente ciclo

---

Sugerencias futuras: integrar un flujo de CI que ejecute build, firma con certificados de CI (si aplica) y suba artefactos con checksums; considerar auto-update (Sparkle) si se desea actualización in-app.