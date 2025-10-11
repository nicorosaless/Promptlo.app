# Roadmap para lanzamiento público (100% acabado y seguro)

Este documento lista lo que falta por implementar, revisar y testear antes de publicar la app para usuarios finales, con foco en seguridad, estabilidad y experiencia de instalación sin fricción.

Estado actual (resumen):
- Prewarm del modelo implementado y documentado (desactivable via `PROMPTLO_DISABLE_PREWARM=1`).
- Progreso de descarga real (stream de Ollama) con ETA y smoothing en la UI.
- UI principal simplificada; Quick Setup colapsable.
- Script de build que empaqueta `.app` y genera `.zip` listo para distribución.
- Repositorio unificado sin submódulos accidentales.

A continuación, backlog ordenado por prioridad.

## 1) Renombrado completo a “Promptlo” (branding)
- Cambiar Target/Producto en Xcode de OptiPrompt → Promptlo.
- Actualizar `PRODUCT_BUNDLE_IDENTIFIER` (p.ej. `com.tuorg.Promptlo`).
- Renombrar esquemas a “Promptlo” y limpiar referencias residuales.
- Revisar iconografía/nombres en menús, notificaciones y UI.
- Revisar docs: README, PACKAGING, capturas, scripts.
- Aceptación: proyecto compila y genera `Promptlo.app` y `Promptlo.app.zip`; ningún string “OptiPrompt” visible para el usuario.

## 2) Empaquetado, firma y notarización (macOS)
- Activar Hardened Runtime y mínimos entitlements necesarios.
- Firma con Developer ID Application (Apple).
- Notarizar con `notarytool` y “staple” al `.app`.
- Verificar que los binarios del venv embebido (Python y dependencias) están firmados o incluidos de forma compatible con Gatekeeper.
- Añadir tarea al script para `codesign --verify --deep --strict` y `spctl --assess` post-build.
- Aceptación: `.app` abre sin advertencias/override en un Mac limpio; `spctl --assess` y `codesign --verify` pasan; notarización OK.

## 3) Sandboxing y permisos (evaluación práctica)
- Valorar viabilidad de App Sandbox dado que se lanza un proceso Python; si no es viable, mantener fuera de sandbox con Hardened Runtime y justificarlo.
- Permisos de Accesibilidad: flujo de onboarding claro y comprobación/solución de estado (con enlace directo a Preferencias del Sistema).
- Aceptación: onboarding pide permiso cuando es necesario; la app funciona tras concederlos; no hay cuelgues al denegar.

## 4) Backend embebido y dependencias (confiabilidad + supply-chain)
- Pinar `requirements.txt` con versiones y hashes (`pip-compile` o `--require-hashes`).
- `prepare_backend.sh`: reproducible (sin instalar de más), con logs claros y fallo temprano.
- Verificar portabilidad del venv embebido: rutas relativas, shebangs, ejecutables marcados +x.
- Pruebas de cold start: tiempos aceptables con modelos ligeros.
- Aceptación: build limpia reproduce el venv y el backend responde; verificación de hashes pasa; arranque estable.

## 5) UX y flujo de onboarding final
- Mensajes de estado claros (backend remoto vs local, modelo seleccionado/no instalado).
- Botón “Install model” directo desde Settings con feedback de progreso (ya existe) y notificación al completar.
- Tooltips en controles clave.
- Aceptación: prueba de usuario (no técnica) puede instalar modelo, optimizar texto y entender estados sin leer docs.

## 6) Rendimiento y robustez
- Medir TTFB/total y memoria en:
  - Primer optimize (cold) vs warmed.
  - Con 1–2GB de modelos y CPU/GPU típicos.
- Timeouts y reintentos razonables (health/optimize/download).
- Comportamiento offline/ollama no disponible: mensajes útiles + fallback si procede.
- Aceptación: TTFB inicial dentro de lo esperado; errores presentan guías claras; no hay bloqueos UI.

## 7) Seguridad y privacidad
- Sin telemetría por defecto. Si se añade, opt‑in explícito y anónimo.
- Política de privacidad básica en el repo; licencia del proyecto y créditos de dependencias/modelos.
- Revisar que no se filtra contenido sensible en logs por defecto.
- Aceptación: revisión manual de logs y rutas de red; docs de privacidad presentes.

## 8) Distribución y updates
- Decidir formato de entrega: `.dmg` con fondo + link a `Applications`, o `.zip` (mínimo viable).
- (Opcional) Actualizaciones automáticas (Sparkle 2) con firma EdDSA y feed.
- Homebrew Cask (opcional) para power users.
- Aceptación: artefacto listo y documentos “Cómo instalar/actualizar”.

## 9) Localización mínima
- EN/ES para cadenas visibles.
- Aceptación: selección de idioma del sistema refleja cadenas básicas (nombre, menús, onboarding).

## 10) Documentación final
- README para usuarios (instalación, requisitos, troubleshooting).
- PACKAGING para maintainers (build, firma, notarizar, checklist de release).
- CHANGELOG desde v0.1.
- Aceptación: alguien externo puede construir y firmar siguiendo el documento sin fricción.

---

# Plan de pruebas (QA)

## Unit / Component (Swift)
- SettingsManager: persistencia y migraciones (incl. rutas de Application Support renombradas).
- HotkeyManager: validación y registro de atajos (con simulaciones).
- BackendProcessManager: resolución de rutas, arranque/stop, estado `lastHealthOK`.
- OllamaClient: manejo de errores (HTTP status, decoding, network).

## Integración
- Backend embebido: health → optimize (texto simple) con modelo instalado.
- Pull de modelo: transición `missing → downloading → verifying → installed` + progreso y ETA.
- Prewarm: se ejecuta una sola vez por arranque si no está deshabilitado.

## UI / E2E (macOS)
- Onboarding de permisos de Accesibilidad (aceptar/denegar y reintentar).
- Hotkey global: captura, optimize y reemplazo del texto seleccionado; restauración del portapapeles si procede.
- Settings: cambiar modelo, instalar uno nuevo, seleccionar recomendado.
- Flujo de error: Ollama no instalado / backend remoto caído / puerto ocupado.

## Seguridad
- `codesign --verify --deep --strict` OK en `.app`.
- `spctl --assess --type execute --verbose` OK.
- Notarización `notarytool submit` y `stapler staple` OK.
- Verificación de hashes de `pip` (`--require-hashes`): OK en build limpia.

## Compatibilidad
- macOS 13/14/15 (mínimo soportado a decidir).
- CPU Intel y Apple Silicon (si aplica; priorizar Apple Silicon).

---

# Checklist de Release

1. Branding Promptlo aplicado en proyecto/artefactos.
2. Build Release firmado + Hardened Runtime + notarizado.
3. Validaciones `codesign` y `spctl` superadas.
4. Backend embebido verificado; venv reproducible con hashes.
5. Pruebas E2E pasan en máquina limpia (usuario estándar).
6. README/INSTALL actualizados; PRIVACY/LICENCE incluidas.
7. Generar `.zip` o `.dmg` final y subir a GitHub Releases.
8. (Opcional) Publicar Cask de Homebrew / feed de Sparkle.

---

# Timeline sugerido (orientativo)
- Día 1–2: Renombrado + build estable + UI/strings + docs.
- Día 3–4: Firma, Hardened Runtime, notarización + verificación en macOS limpio.
- Día 5: Revisión de seguridad / privacidad + pruebas E2E y compatibilidad.
- Día 6: Empaquetado final, publicación y anuncio.

# Definition of Done
- Usuario descarga y abre `Promptlo.app` sin advertencias ni dependencias manuales.
- Puede instalar un modelo recomendado, optimizar un texto con atajo global, y ver resultados sin errores.
- Firma/notarización válidas; sin permisos inesperados; documentación suficiente.
