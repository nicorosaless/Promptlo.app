# OptiPrompt – Primera Ejecución

Esta guía te asegura que, tras descargar la app, todo funcione a la primera usando Ollama y un modelo recomendado ligero (<2GB).

## 1. Requisitos
- macOS (ARM/Intel) con permisos para ejecutar apps descargadas.
- Conexión a Internet para descargar Ollama y un modelo.

## 2. Instalar Ollama
1. Visita: https://ollama.com/download
2. Instala y abre Ollama (se quedará como servicio en segundo plano).
3. Verifica en terminal:
   ```bash
   ollama list
   ```
   Si no aparece ningún modelo, continúa con el paso 3.

## 3. Descargar un modelo recomendado
Modelos ligeros sugeridos (aprox <2GB):
- `gemma2:2b`
- `llama3.2:1b`
- `phi3:mini`

Ejemplo:
```bash
ollama pull gemma2:2b
```

Puedes listar modelos instalados:
```bash
aollama list
```

## 4. Ejecutar la App
1. Abre OptiPrompt.
2. La app intentará:
   - Localizar `backend_py/app.py` embebido (se copia dentro del bundle en `Contents/Resources/backend_py`).
   - Si no encuentra esa ruta, probará rutas ascendentes y finalmente la ruta personalizada si la definiste en Settings.
   - Lanzar el backend interno (si `Auto Start Backend` está activado en Settings).
   - Hacer health check al endpoint `http://127.0.0.1:8080/api/health`.
   - Seleccionar automáticamente un modelo recomendado si el actual no existe.
3. Si no hay modelos detectados, se mostrará el onboarding explicativo.

## 5. Panel de Settings
- Backend URL: normalmente `http://127.0.0.1:8080`.
- Auto Start Backend: mantenlo activado para que la app lance el backend Python.
- Ruta personalizada backend: si empaquetas el backend en otro lugar, pon la ruta absoluta a `app.py`.
- Botón Health: comprueba sólo el proceso / endpoint básico.
- Test API: hace llamada a `/api/health` y muestra resultado textual.
- Chips de modelos: selecciona el modelo activo; si no existe localmente y haces una optimización, el backend intentará `pull` automático.

## 6. Flujo de Optimización
1. Selecciona texto en otra app.
2. Pulsa el atajo (por defecto `cmd+shift+o`).
3. Si está activado Replace Automatically y todo va bien, se reemplaza tu selección con el texto optimizado.
4. Notificación "Optimizado" aparece (si está habilitado).

## 7. Fallback
Si Ollama no responde o el modelo aún no está descargado:
- Se usa un fallback sencillo (limpieza + punto final) para no bloquear.
- Cuando el modelo termine de descargarse, posteriores optimizaciones ya usarán el modelo real.

## 8. Solución de Problemas
| Problema | Causa probable | Acción |
|----------|----------------|--------|
| Indicador rojo (Stopped) | Backend no lanzó | Revisa ruta de `backend_py` o define ruta personalizada. |
| Indicador naranja perpetuo | Health no responde | Confirma puerto libre, que Python arrancó y no hay firewall bloqueando 8080. |
| Fallback constante | Modelo ausente o error en Ollama | Ejecuta `ollama list` y `ollama pull <modelo>`. |
| Atajo no funciona | Permisos accesibilidad / conflicto | Revisa System Settings > Privacy & Security > Accessibility. |
| Texto no se reemplaza | Replace Automatically desactivado | Activa en Settings. |

## 9. Limpieza / Logs
- Logs del backend se imprimen en la consola (stdout/stderr) capturada por la app.
- Para depurar más: abre el backend manualmente:
  ```bash
  cd backend_py
  uvicorn app:app --reload --port 8080
  ```

## 10. Actualizaciones futuras sugeridas
- Streaming de tokens.
- Indicador de progreso de `pull`.
- Panel de logs persistente.

---
¡Listo! Si sigues estos pasos deberías tener una experiencia funcional inmediata.
