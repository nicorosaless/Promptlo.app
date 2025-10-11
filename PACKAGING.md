# Empaquetado de OptiPrompt con Backend Embebido

Este documento describe cómo generar un .app que incluya el backend Python listo para ejecutar sin intervención del usuario.

## 1. Backend Python y venv externo
El backend Python se copia como código fuente al bundle en `Contents/Resources/backend_py`. El venv ya no se empaqueta dentro del .app; en su lugar, la app puede crear un venv externo en `~/Library/Application Support/Promptlo/venv` en el primer arranque basándose en `requirements.txt` embebido. Para desarrollo local puedes preparar un venv fuera de Resources:

```bash
./Scripts/prepare_backend.sh   # crea/actualiza build/backend_venv (NO se empaqueta)
```

## 2. Incluir backend_py en el bundle
Opciones:
**A. Folder Reference (simple)**
1. Arrastra `OptiPrompt/OptiPrompt/OptiPrompt/Resources/backend_py` a Xcode.
2. Selecciona: "Create folder references" y marca el target `OptiPrompt`.
3. Verifica en Build Phases > Copy Bundle Resources que aparece `backend_py`.

**B. Run Script (recomendado para control y exclusiones)**
1. Añade un nuevo "Run Script Phase" antes de "Copy Bundle Resources".
2. Contenido:
```bash
bash "${SRCROOT}/Scripts/copy_backend_resources.sh"
```
3. Asegúrate de que existe `Scripts/copy_backend_resources.sh` (incluido en repo).

Después del build puedes validar:
```bash
./VERIFY_BACKEND.sh /ruta/a/OptiPrompt.app
```
Si falta, verás: `FALTA: no se encontró backend_py/app.py`.

## 3. Prewarm automático
Al primer arranque el `BackendProcessManager` hará health-check y un prewarm (llamada optimize mínima) para que el primer uso real sea más rápido. Se puede desactivar estableciendo la variable de entorno `PROMPTLO_DISABLE_PREWARM=1`.

## 4. Build / Archive
Usar Xcode (Product > Archive) o línea de comando:
```bash
xcodebuild -scheme OptiPrompt -configuration Release build
```
El backend será invocado mediante:
- Vía `BackendProcessManager` que detecta primero `Bundle.main.resourcePath + /backend_py/app.py`.
-- Si existe venv externo gestionado por la app, se usará su intérprete; si no, `/usr/bin/env python3`.

## 5. Firma y Notarización (opcional)
Si distribuyes fuera de App Store, puedes usar el script incluido:

```bash
export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID1234)"
export TEAM_ID="TEAMID1234"
export NOTARY_PROFILE="PROMPTLO_NOTARY"   # configurado con xcrun notarytool store-credentials
./Scripts/sign_and_notarize.sh build/Promptlo.app
```

## 6. Limpieza / Actualización Dependencias
Para actualizar dependencias del backend durante desarrollo local:
```bash
rm -rf build/backend_venv
./Scripts/prepare_backend.sh
```

## 7. Estrategias Alternativas
- PyInstaller / Nuitka para un solo ejecutable (reduce dependencia runtime, aumenta tamaño inicial).
- zipapp + bootstrap minimal (requiere Python host, menor tamaño).

## 8. Comprobación Post-Instalación
En máquina limpia (sin fastapi instalado globalmente):
1. Ejecutar la app.
2. Ver logs: `[BackendProcess] Launched python backend`.
3. Probar: `curl http://127.0.0.1:8080/api/health` => debe responder.

## 9. Errores Comunes
| Mensaje | Solución |
|---------|----------|
| No se encontró backend_py/app.py | Usa folder reference o añade Run Script + rehacer build (ver sección 2). |
| ImportError fastapi/httpx | Venv no creado -> ejecutar prepare_backend.sh. |
| Health no responde | Puerto ocupado o Ollama no iniciado. Verifica `ollama list`. |

## 10. Próximos Pasos (Opcional)
- Empaquetar logging persistente.
- Añadir comprobación de versión mínima de Ollama.
- Implementar streaming real de tokens.

---
Fin.
