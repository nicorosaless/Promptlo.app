# OptiPrompt – Plan de Enfoque Actual

Este documento sustituye al contenido previo. Objetivo: centrar el trabajo en cinco ejes clave.

## 1. Optimización (Sync + WebSocket)
Objetivo: Dos caminos limpísimos y fiables.
Tareas:
- [ ] Confirmar endpoint REST `/api/optimize` (tiempo < 3s para prompts cortos con modelo caliente).
- [ ] Implementar cliente WebSocket (`/ws/optimize`) en Swift (`OllamaClient`): abrir, enviar JSON init, recibir chunks.
- [ ] Auto-fallback: si WS falla -> usar REST y notificar degradación.
- [ ] Timeout streaming (ej. 12s sin chunk => cerrar + fallback).
- [ ] Añadir métrica simple: duración total (ms) + tamaño salida.
- [ ] Unificar limpieza de texto (formateo) en cliente (el backend ya no muta en modo streaming).

Definición de Hecho:
Se puede lanzar optimize desde hotkey; si el WS responde se ve texto incremental; si no, retorna completo sin bloquear la UI.

## 2. Ollama Hub (Model Management)
Objetivo: Gestión completa y robusta.
Tareas:
- [ ] Mostrar lista instalada + recomendados (fuente: `/api/health`).
- [ ] Pull: botón -> muestra progreso porcentual + ETA (poll cada 1s) hasta success.
- [ ] Delete: elimina y refresca lista; si era el modelo activo, escoger alternativa.
- [ ] Estado: badges (Instalado / Descargando / Error / Eliminando).
- [ ] Superficies de error: cualquier fallo pull/delete visible (Toast / banner).
- [ ] Acción masiva (Descargar todos recomendados) con barra agregada.
- [ ] Persistir modelo activo inmediatamente tras selección.

Definición de Hecho:
Puedo instalar/eliminar modelos y ver progreso y errores sin abrir consola.

## 3. Hotkeys (Atajo Global)
Objetivo: Flujo confiable de captura → optimización → reemplazo.
Tareas:
- [ ] Verificar registro en arranque y re‑registro tras cambio en Settings.
- [ ] Manejo de fallo permisos (accesibilidad) con mensaje dirigido.
- [ ] Pipeline: capturar selección, enviar optimize (WS preferente), reemplazar texto final.
- [ ] Indicador visual breve (HUD o notificación) con: “Optimizado (1200ms, modelo X)”.
- [ ] Cancelación: permitir ESC mientras llega respuesta (abandona reemplazo).

Definición de Hecho:
Pulsar el atajo produce sustitución consistente en cualquier app soportada.

## 4. Latencia y Rendimiento
Objetivo: Minimizar TTFB y tiempo total.
Tareas:
- [ ] Pre‑warm: hacer un generate corto ("ping") al abrir la app si modelo instalado.
- [ ] Reducir `num_predict` por defecto (ej. 160) y permitir override en Settings avanzada.
- [ ] Medir y loggear: (t0) hotkey, (t1) primer chunk, (t2) fin.
- [ ] Mostrar promedio últimas N optimizaciones en Settings.
- [ ] Ajustar concurrencia: evitar dos optimizaciones simultáneas (bloqueo suave con cola 1).

Definición de Hecho:
Prompts cortos habituales < 1.5s primer chunk con modelo caliente local 2B.

## 5. Limpieza de Código & Calidad
Objetivo: Menos deuda, más claridad.
Tareas:
- [ ] Eliminar restos de endpoints antiguos (SSE / raw) en cliente Swift.
- [ ] Nombrado consistente (OptimizePipeline vs OptimizationPipeline) y comentarios concisos.
- [ ] Separar BackendService responsabilidades (quizás dividir ModelHubService / OptimizeService si está mezclado).
- [ ] Añadir mínimo de tests: 1 de modelo, 1 de hotkey stub, 1 de parse WS chunk, 1 Python (pull + optimize).
- [ ] Añadir `README` sección “Arquitectura Resumida”.
- [ ] Script rápido para lanzar backend (verifica dependencias y muestra rutas).
- [ ] Linter Swift (swiftformat / swiftlint si ya aceptable) – opcional si no se quiere dependencia.

Definición de Hecho:
Repos limpio de código muerto y con instrucciones claras para contribuir.

## Checklist de Integración Final
- [ ] Optimización sin bloqueos (REST + WS).
- [ ] Hub estable con feedback.
- [ ] Hotkey reproducible.
- [ ] Latencia medida y reducida.
- [ ] Código limpiado y documentado.

## Métricas a vigilar (manual inicial)
- Primer chunk (ms).
- Duración total.
- Porcentaje de fallbacks REST.
- Errores de pull/delete.

---
Última actualización: ${DATE}
- Feedback visual en UI para: estado de salud del backend, progreso de pull, errores de red.
- Botón en Settings para re-mostrar el onboarding tras haberlo cerrado.
- Streaming de generación (usar endpoint streaming Ollama) y actualización incremental.
- Cancelación de solicitudes en curso (Task management / ids).
- Métricas básicas (tiempo de respuesta visible, contador de tokens si se expone).
- Tests unitarios Swift (OllamaClient, HotkeyManager) y Python (funciones ollama_*).
- Empaquetado/Distribución: script para crear .app + bundle backend (venv) / notarización.
- Modo segura: sanitizar/copiar sin formato (si se hace captura desde portapapeles futura).

## 🧪 Ideas Futuras / Backlog
- Soporte multi-modelo por conversación (memoria por sesión + historial).
- Ajustes avanzados: temperatura, top_k, top_p si Ollama lo soporta vía generate.
- Modos predefinidos (Resumir, Pulir Estilo, Corregir Gramática) como plantillas de prompt.
- Integración con portapapeles directo (capturar selección actual sin pegar manual).
- Integración menubar (status + acceso rápido a optimizar).
- Notificaciones cuando finaliza pull largo de un modelo grande.
- Cifrado/seguridad: sandbox del backend / restricción de red.
- Plugin architecture para distintos backends (OpenAI, Local LlamaCpp, etc.).

## 📂 Estructura Clave
- `OptiPrompt/` (SwiftUI macOS App)
- `backend_py/` (FastAPI backend + script prueba)

## 🔍 Verificación Actual
Build Swift: OK (errores previos solventados). Backend: endpoints responden (necesita entorno Ollama para rama principal). Fallback operativo sin Ollama.

## ⚙️ Próximos Pasos Recomendados (Orden Sugerido)
1. Pasar `selectedModel` al payload en `OllamaClient` y validar en backend.
2. UI de estado (badge verde/amarillo/rojo) según /health.
3. Re-mostrar onboarding desde Settings (toggle / botón).
4. Manejo de progreso/pull (polling simple mostrando spinner mientras no aparezca el modelo).
5. Tests unitarios mínimos (1 por capa) y script CI básico.
6. Opcional: streaming y cancelación para UX fluida.

## 📝 Notas
- El auto-pull no garantiza disponibilidad inmediata del modelo; la app debería informar que puede tardar.
- El límite <2GB es heurístico; podría parametrizarse en Settings.
- Mantener separar `OllamaClient` permite cambiar a streaming sin romper la UI.

---
Última actualización: (rellenar fecha cuando se modifique este archivo).
