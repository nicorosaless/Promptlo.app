# OptiPrompt

Aplicación macOS para optimizar prompts localmente usando modelos gestionados por Ollama.

## Características Clave
- Hotkey global: selecciona texto en cualquier app, lo optimiza y reemplaza.
- Doble modo de ejecución: HTTP directo o WebSocket (streaming incremental).
- Backend FastAPI embebido + venv (no requiere que el usuario instale dependencias Python manualmente).
- Prewarm automático del modelo para reducir la latencia del primer uso.
- Métricas (TTFB y duración total) y notificaciones.
- Gestión de modelo seleccionado y fallback si no está instalado.

## Primer Uso (Usuario Final)
1. Instala Ollama desde https://ollama.com/download y ejecuta la app (deja el daemon corriendo).
2. (Opcional) Descarga un modelo ligero en terminal:
   ```bash
   ollama pull gemma2:2b
   ```
3. Abre OptiPrompt.app. Verás la ventana principal y tras unos segundos el backend quedará listo (prewarm auto).
4. Abre cualquier editor, selecciona texto y pulsa el atajo por defecto `⌘⇧O` (cmd+shift+o).
5. El texto se reemplazará por la versión optimizada; notificación con latencia y modelo.

Si el modelo no estaba instalado, el backend intentará instalarlo (puede tardar) o hará fallback temporal.

## Atajos / Ajustes
- Cambia modelo, system prompt y modo streaming en Ajustes (icono engranaje o menú Settings).
- Puedes desactivar reemplazo automático para sólo ver resultado y copiarlo.

## Streaming WebSocket
Si el modelo y entorno colaboran, verás el contenido aparecer de forma incremental. Si no hay streaming real (modelo demasiado rápido) el resultado llega casi completo; igualmente se muestra. El sistema hace fallback a HTTP si falla el WS.

## Estructura Simplificada
```
OptiPrompt.app
  Contents/
    MacOS/ (binario Swift)
    Resources/
      backend_py/
        app.py
        requirements.txt
        venv/ (dependencias Python)
```

## Prewarm
En el primer arranque tras health se lanza una petición ligera a `/api/optimize` para cargar pesos en memoria. Se puede desactivar con la variable `OPTIPROMPT_DISABLE_PREWARM=1`.

## Desarrollo Rápido
```bash
# Preparar venv embebido (si cambias requirements)
./Scripts/prepare_backend.sh
# Ejecutar backend manual (opcional)
python OptiPrompt/OptiPrompt/OptiPrompt/Resources/backend_py/app.py
# Lanzar app desde Xcode
```

## Problemas Comunes
| Síntoma | Causa | Solución |
|--------|-------|----------|
| WS no muestra incremental | Modelo responde en un bloque o compresión | Forzar modo char env vars (ver PACKAGING.md) o aceptar flush final |
| Error fastapi import | venv no creado | Ejecutar `prepare_backend.sh` |
| Modelo no encontrado | No instalado en Ollama | `ollama pull gemma2:2b` |
| TTFB alto primer uso | Modelo cold start | Prewarm (ya automático) |

## Licencia
MIT (añade aquí tu texto de licencia si aplica).

---
Documento generado para distribución inicial. Ajusta según evolucione el proyecto.
