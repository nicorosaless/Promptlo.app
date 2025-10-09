# OptiPrompt - Especificación del Hub de Modelos (Ollama)

## Objetivo
Proporcionar una experiencia fiable para visualizar, descargar, verificar, seleccionar y eliminar modelos de Ollama desde la UI de OptiPrompt, con estados claros y recuperables ante fallos.

---
## Flujo General
1. Al abrir la pestaña **Modelos** se hace un `GET /api/health`.
2. Se construye la lista con:
   - `available_models` (instalados)
   - `model_sizes` (bytes → human friendly)
   - `recommended` (subset heurístico < 2GB + tabla estática de sugeridos)
3. Cada fila de modelo se renderiza según máquina de estados local.
4. Acciones de usuario:
   - Descargar (si no instalado)
   - Seleccionar (si instalado y distinto al seleccionado)
   - Eliminar (si instalado)
5. Tras cada acción se hace transición de estado y se inicia un ciclo de verificación (polling health) hasta confirmar el cambio.

---
## Máquina de Estados (por modelo)
```
IdleInstalled --------> Deleting ----------X-----------+----> Error
    |                        | (ollama ok)   | fallo (HTTP/timeout)
    |                        v               v
    |                     VerifyingDelete -> Error
    |                        | success
    |                        v
Missing --------> Downloading -----> VerifyingPull -----> IdleInstalled
    |                 | fallo            | fallo              |
    |                 v                  v                   |
    +--------------> Error <-------------+--------------------+
```
Estados clave:
- Missing: no aparece en `available_models`.
- Downloading: petición `pull_model` enviada.
- VerifyingPull: esperando que aparezca en `health` tras pull.
- IdleInstalled: modelo presente y sin operación activa.
- Deleting: petición de borrado iniciada.
- VerifyingDelete: esperando que desaparezca de `health`.
- Error: última operación falló (se muestra icono y botón reintentar).

---
## Endpoints Backend
### 1. `GET /api/health`
Respuesta:
```json
{
  "status": "ok",
  "ollama_connected": true,
  "ollama_url": "http://127.0.0.1:11434",
  "available_models": ["gemma2:2b", "phi3:3.8b"],
  "model_sizes": {"gemma2:2b": 1811939328},
  "recommended": ["gemma2:2b", "phi3:3.8b"]
}
```

### 2. `POST /api/pull_model`
Request:
```json
{ "model": "gemma2:2b" }
```
Respuesta (éxito inmediato del pull request, no garantiza aparición instantánea):
```json
{ "success": true, "model": "gemma2:2b", "action": "pull" }
```
Mejora propuesta: devolver campo `started: true` y estimar bytes si Ollama los expone (futuro).

### 3. Delete (variantes soportadas)
Preferente:
`POST /api/delete_model`  body `{ "model": "gemma2:2b" }`
Alternativas fallback:
- `DELETE /api/delete_model/gemma2:2b`
- `DELETE /api/delete_model?model=gemma2:2b`

Respuesta éxito:
```json
{ "success": true, "model": "gemma2:2b", "action": "delete" }
```
Si el modelo ya no existía:
```json
{ "success": true, "model": "gemma2:2b", "action": "delete", "detail": "Already absent" }
```
Errores devuelven HTTP 4xx / 5xx con detalle.

---
## Verificación tras Pull
1. Lanzar `pull_model` => estado Downloading.
2. Tras respuesta `success` iniciar polling:
   - Intervalo inicial: 400ms, hasta 20 intentos o 8s.
   - Cada intento: `GET /api/health`.
   - Si aparece el modelo ⇒ VerifyingPull -> IdleInstalled.
   - Si se agota el tiempo ⇒ Error (mensaje: "Pull timeout — reintentar").

## Verificación tras Delete
1. Lanzar delete ⇒ Deleting.
2. Backend ya intenta verificar desaparición (loop interno). Aún así la UI debe:
   - Poll cada 400ms hasta 10 intentos (4s). 
   - Si modelo desaparece ⇒ IdleInstalled (para ese modelo ya no se renderiza; la fila se elimina o pasa a Missing si se mantiene listado estático de recomendados).
   - Si persiste ⇒ Error ("Delete verification timeout").

---
## Protocolo de UI (Pseudocódigo)
```swift
struct ModelRowView: View {
  enum State { case missing, downloading(progress: Double?), verifyingPull, installed, deleting, verifyingDelete, error(String) }
  @State var state: State

  func onDownload() {
    state = .downloading(progress: nil)
    pullModel(model) { res in
      if res.success { startAppearPolling() } else { state = .error(res.detail ?? "Pull failed") }
    }
  }

  func startAppearPolling() {
    state = .verifyingPull
    pollUntil(maxAttempts: 20, interval: 0.4) { health.available.contains(model) } success: {
      state = .installed
    } failure: {
      state = .error("Pull timeout")
    }
  }

  func onDelete() {
    state = .deleting
    deleteModel(model) { res in
      if res.success { startDisappearPolling() } else { state = .error(res.detail ?? "Delete failed") }
    }
  }

  func startDisappearPolling() {
    state = .verifyingDelete
    pollUntil(maxAttempts: 10, interval: 0.4) { !health.available.contains(model) } success: {
      // remover fila si no es recomendación, o state = .missing si sí lo es
    } failure: {
      state = .error("Delete timeout")
    }
  }
}
```

---
## Estrategia de Reintentos / Errores
- Errores de red: mostrar icono ⚠️ y botón “Reintentar”.
- Timeout apareciendo/desapareciendo: ofrecer “Reintentar verificación” sin relanzar operación costosa.
- Si falla `pull_model` con 500/502/timeout: reintentar hasta 2 veces antes de mostrar Error.

---
## Selección de Modelo
- Cambio de selección (radio / botón Seleccionar) es instantáneo y se persiste (`selectedModel`) sin esperar a nada.
- Si se elimina el modelo actualmente seleccionado: elegir otro disponible priorizando recommended, luego cualquiera.

---
## Feedback Visual (Resumen)
| Estado              | Icono / Indicador                | Acciones habilitadas |
|---------------------|----------------------------------|----------------------|
| missing             | Botón Descargar                  | Descargar            |
| downloading         | Spinner + “Descargando…”         | (ninguna)            |
| verifyingPull       | Spinner + “Verificando…”         | (ninguna)            |
| installed           | Check / botón Seleccionar/Eliminar | Seleccionar, Eliminar|
| deleting            | Spinner + “Eliminando…”          | (ninguna)            |
| verifyingDelete     | Spinner + “Verificando…”         | (ninguna)            |
| error               | Icono ⚠️ + mensaje + Reintentar  | Reintentar / Cancel  |

---
## Mejora del Endpoint `pull_model` (Propuesta Futura)
Agregar respuesta enriquecida:
```json
{ "success": true, "model": "mistral:7b", "action": "pull", "detail": "started", "estimated_size": 4210123456 }
```
Si Ollama ofreciera streaming de progreso (chunk events) se podría abrir una conexión stream y actualizar `progress` 0–1.

---
## Ejemplos de Errores
Pull fallido (modelo inexistente):
```json
{ "success": false, "model": "foo:9b", "action": "pull", "detail": "Pull failed" }
```
Delete fallo interno:
```json
{"detail": "Delete verification failed"}
```
La UI debe mapear HTTP != 200 a estado `.error(detail)`.

---
## Checklist Implementación
- [ ] Añadir polling externo en UI (aparecer/desaparecer) independiente del backend.
- [ ] Integrar máquina de estados por modelo (estructura observable / diccionario).
- [ ] Mostrar mensajes de error inline con botón Reintentar.
- [ ] Reintentos limitados automatizados (pull 2x, delete 1x).
- [ ] Persistir última operación para debug (log interno).
- [ ] (Opcional) Telemetría simple: timestamps de descarga / eliminación.

---
## Notas Técnicas
- Evitar dormir demasiado tiempo: total esperado < 8s para pull y < 4s para delete.
- Polling consolidado: si múltiples modelos están en verificación, agrupar health calls (batch cada 400ms) en vez de uno por modelo.
- Acciones simultáneas: permitir varias descargas; bloquear eliminación y descarga del mismo modelo a la vez.
- Acceso concurrente: usar actor / MainActor para actualizar estados en SwiftUI.

---
*Última actualización: (rellenar al modificar)*
